import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:dbus/dbus.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart' as wm;

import 'app_update.dart';
import 'host_runtime.dart';
import 'update_download.dart';
import 'update_unix.dart';
import 'update_windows.dart';

enum _CloseChoice { background, exit }

/// Keeps the Sunshine process alive when the main window is hidden in the tray.
class DesktopLifecycle {
  DesktopLifecycle(
    this._host,
    this._context, {
    @visibleForTesting bool? isMacOS,
    @visibleForTesting this.setupTray,
  }) : _isMacOS = isMacOS ?? Platform.isMacOS {
    _lifecycle = AppLifecycleListener(onExitRequested: _onExitRequested);
  }

  @visibleForTesting
  static const macChannel = MethodChannel('sm_remote/desktop_lifecycle');

  final HostRuntime _host;
  final BuildContext Function() _context;
  final bool _isMacOS;
  @visibleForTesting
  final bool Function()? setupTray;
  late final AppLifecycleListener _lifecycle;
  wm.Window? _window;
  wm.ListenerId? _windowListener;
  TrayIcon? _tray;
  bool _trayReady = false;
  Menu? _menu;
  final List<MenuItem> _menuItems = [];
  bool _dialogOpen = false;
  bool _exitConfirmed = false;

  Future<void> initialize() async {
    if (_isMacOS) {
      macChannel.setMethodCallHandler(_onMacMethodCall);
      await macChannel.invokeMethod<void>('initialize');
    } else {
      final manager = wm.WindowManager.instance;
      final windows = manager.getAll();
      _window =
          manager.getCurrent() ?? (windows.length == 1 ? windows.single : null);
      for (final window in windows) {
        if (!identical(window, _window)) window.dispose();
      }
      if (_window == null) throw StateError('找不到桌面主窗口');
      _windowListener = _window!.addListener((event) {
        if (event is wm.WindowCloseRequestedEvent && !_exitConfirmed) {
          event.request.cancel();
          if (!_dialogOpen) unawaited(_askClose());
        }
      });
    }
    if (setupTray != null) {
      _trayReady = setupTray!();
      return;
    }
    _initTray();
  }

  Future<void> _onMacMethodCall(MethodCall call) async {
    if (call.method == 'closeRequested' && !_exitConfirmed && !_dialogOpen) {
      unawaited(_askClose());
    }
  }

  void _initTray() {
    final tray = TrayIcon.create();
    if (tray == null) return;
    Menu? menu;
    MenuItem? open;
    MenuItem? exit;
    void cleanupTray() {
      tray.setContextMenu(null);
      tray.dispose();
      menu?.dispose();
      open?.dispose();
      exit?.dispose();
    }

    try {
      final icon = ImageAsset.fromAsset('assets/tray_icon.png');
      if (icon != null) {
        tray.icon = icon;
      } else if (_isMacOS) {
        tray.setTitle('SM');
      }
      tray.setTooltip('SM 远程');
      menu = Menu.create();
      if (menu == null) {
        cleanupTray();
        return;
      }
      open = MenuItem.createWithLabelAndType('打开主界面', MenuItemType.normal);
      exit = MenuItem.createWithLabelAndType('退出并停止被控', MenuItemType.normal);
      if (open == null || exit == null) {
        cleanupTray();
        return;
      }
      open.addListener((event) {
        if (event is MenuItemClickedEvent) unawaited(_showWindow());
      });
      exit.addListener((event) {
        if (event is MenuItemClickedEvent) unawaited(_exitFromTray());
      });
      menu.addItem(open);
      menu.addSeparator();
      menu.addItem(exit);
      tray.setContextMenu(menu);
      tray.setContextMenuTrigger(ContextMenuTrigger.rightClicked);
      tray.addListener((event) {
        if (event is TrayIconClickedEvent ||
            event is TrayIconDoubleClickedEvent) {
          unawaited(_showWindow());
        }
      });
      if (!tray.setVisible(true)) {
        cleanupTray();
        return;
      }
      _tray = tray;
      _trayReady = true;
      _menu = menu;
      _menuItems.addAll([open, exit]);
    } on Exception {
      cleanupTray();
      // A missing tray must never turn the close button into a hidden window.
    }
  }

  Future<void> _askClose() async {
    final context = _context();
    if (!context.mounted) return;
    _dialogOpen = true;
    try {
      final choice = await showDialog<_CloseChoice>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: const Text('关闭主界面？'),
          content: const Text('后台运行可继续接受远程连接；退出软件会停止本机被控并断开正在进行的连接。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, _CloseChoice.background),
              child: const Text('后台运行'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, _CloseChoice.exit),
              child: const Text('退出并停止被控'),
            ),
          ],
        ),
      );
      if (choice == _CloseChoice.background) {
        if (!_trayReady ||
            (!_isMacOS && Platform.isLinux && !await _hasTrayHost())) {
          _message('当前桌面没有可用的系统托盘，主界面将保持打开。');
          return;
        }
        await _hideWindow();
      } else if (choice == _CloseChoice.exit) {
        await _stopAndExit();
      }
    } finally {
      _dialogOpen = false;
    }
  }

  Future<void> _hideWindow() async {
    if (_isMacOS) {
      await macChannel.invokeMethod<void>('hideToBackground');
      return;
    }
    _window?.hide();
  }

  Future<void> _showWindow() async {
    if (_isMacOS) {
      try {
        await macChannel.invokeMethod<void>('showFromBackground');
      } catch (_) {}
      return;
    }
    _window?.show();
    _window?.focus();
  }

  Future<void> _exitFromTray() async {
    if (_dialogOpen) return;
    _dialogOpen = true;
    try {
      await _showWindow();
      if (!await _confirmExit()) return;
      await _stopAndExit();
    } finally {
      _dialogOpen = false;
    }
  }

  Future<AppExitResponse> _onExitRequested() async {
    if (_exitConfirmed) return AppExitResponse.exit;
    if (_dialogOpen) return AppExitResponse.cancel;
    _dialogOpen = true;
    try {
      await _showWindow();
      if (!await _confirmExit()) return AppExitResponse.cancel;
      if (!await _stopHost()) return AppExitResponse.cancel;
      _exitConfirmed = true;
      _releaseNative()?.dispose();
      if (_isMacOS) {
        try {
          await macChannel.invokeMethod<void>('allowExit');
        } catch (_) {}
      }
      return AppExitResponse.exit;
    } finally {
      _dialogOpen = false;
    }
  }

  Future<bool> _confirmExit() async {
    final context = _context();
    if (!context.mounted) return false;
    return await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (context) => AlertDialog(
            title: const Text('确定退出 SM 远程？'),
            content: const Text('退出会停止本机被控并断开正在进行的远程连接。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('确认退出'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> installUpdate(UpdateDownload download) async {
    if (_dialogOpen || _exitConfirmed || (!_isMacOS && _window == null)) {
      throw StateError('当前无法安全地重启应用，请稍后重试或手动安装。');
    }
    _dialogOpen = true;
    try {
      final package = download.file!;
      if (Platform.isWindows) {
        await installWindowsUpdate(package, beforeRestart: _host.stop);
      } else {
        await installUnixUpdate(
          package,
          appImage: appImagePath,
          beforeRestart: _host.stop,
        );
      }
      // The detached updater owns a staged copy and waits for this process.
      await download.discard();
      await _finishExit();
    } finally {
      _dialogOpen = false;
    }
  }

  Future<void> _stopAndExit() async {
    if (!await _stopHost()) return;
    await _finishExit();
  }

  Future<void> _finishExit() async {
    _exitConfirmed = true;
    final window = _releaseNative();
    if (_isMacOS) {
      window?.dispose();
      await macChannel.invokeMethod<void>('terminate');
      return;
    }
    try {
      window?.close();
    } finally {
      window?.dispose();
    }
  }

  Future<bool> _stopHost() async {
    try {
      await _host.stop();
      return true;
    } catch (error) {
      _message('停止被控失败，已取消退出：$error');
      return false;
    }
  }

  void _message(String text) {
    final context = _context();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<bool> _hasTrayHost() async {
    final client = DBusClient.session();
    try {
      final watcher = DBusRemoteObject(
        client,
        name: 'org.kde.StatusNotifierWatcher',
        path: DBusObjectPath('/StatusNotifierWatcher'),
      );
      final registered = await watcher
          .getProperty(
            'org.kde.StatusNotifierWatcher',
            'IsStatusNotifierHostRegistered',
            signature: DBusSignature('b'),
          )
          .timeout(const Duration(seconds: 2));
      return registered.asBoolean();
    } on Exception {
      return false;
    } finally {
      await client.close();
    }
  }

  wm.Window? _releaseNative() {
    if (_isMacOS) {
      macChannel.setMethodCallHandler(null);
    }
    final window = _window;
    _window = null;
    final listener = _windowListener;
    _windowListener = null;
    if (listener != null) window?.removeListener(listener);
    final tray = _tray;
    _tray = null;
    _trayReady = false;
    if (tray != null) {
      tray.setContextMenu(null);
      tray.setVisible(false);
      tray.dispose();
    }
    _menu?.dispose();
    _menu = null;
    for (final item in _menuItems) {
      item.dispose();
    }
    _menuItems.clear();
    return window;
  }

  void dispose() {
    _releaseNative()?.dispose();
    _lifecycle.dispose();
  }
}
