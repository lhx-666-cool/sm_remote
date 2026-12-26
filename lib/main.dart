import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_theme.dart';
import 'autostart.dart';
import 'device.dart';
import 'desktop_lifecycle.dart';
import 'device_ui.dart';
import 'host_runtime.dart';
import 'host_settings.dart';
import 'host_ui.dart';
import 'session.dart';
import 'stream_settings.dart';

void main(List<String> args) => runApp(
  MainApp(
    desktop: Platform.isLinux || Platform.isWindows || Platform.isMacOS,
    autostart: args.contains('--autostart'),
  ),
);

class MainApp extends StatefulWidget {
  const MainApp({this.desktop = false, this.autostart = false, super.key});

  final bool desktop;
  final bool autostart;

  @override
  State<MainApp> createState() => _MainAppState();
}

class _MainAppState extends State<MainApp> {
  static const _themeKey = 'sm_remote.themeMode';
  final _preferences = SharedPreferencesAsync();
  final _light = appTheme(Brightness.light);
  final _dark = appTheme(Brightness.dark);
  ThemeMode? _mode;

  @override
  void initState() {
    super.initState();
    unawaited(_restoreTheme());
  }

  Future<void> _restoreTheme() async {
    try {
      final name = await _preferences.getString(_themeKey);
      final saved = ThemeMode.values
          .where((mode) => mode.name == name)
          .firstOrNull;
      if (mounted && _mode == null && saved != null) {
        setState(() => _mode = saved);
      }
    } on Exception {
      // Keep following the system if local preferences are unavailable.
    }
  }

  Future<void> _openAppearance(BuildContext context) async {
    final current = _mode ?? ThemeMode.system;
    final selected = await showDialog<ThemeMode>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: const Text('外观'),
        children: [
          for (final (mode, label, icon) in const [
            (ThemeMode.system, '跟随系统', Icons.brightness_auto_outlined),
            (ThemeMode.light, '浅色模式', Icons.light_mode_outlined),
            (ThemeMode.dark, '暗色模式', Icons.dark_mode_outlined),
          ])
            ListTile(
              leading: Icon(icon),
              title: Text(label),
              selected: current == mode,
              trailing: current == mode
                  ? const Icon(Icons.check_rounded)
                  : null,
              onTap: () => Navigator.pop(dialog, mode),
            ),
        ],
      ),
    );
    if (!mounted || selected == null || selected == _mode) return;
    setState(() => _mode = selected);
    try {
      await _preferences.setString(_themeKey, selected.name);
    } on Exception {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('外观已切换，但无法保存设置')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SM 远程',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: _light,
      darkTheme: _dark,
      themeMode: _mode ?? ThemeMode.system,
      home: _Library(
        desktop: widget.desktop,
        autostart: widget.autostart,
        onAppearance: _openAppearance,
      ),
    );
  }
}

class _Library extends StatefulWidget {
  const _Library({
    required this.desktop,
    required this.autostart,
    required this.onAppearance,
  });

  final bool desktop;

  final bool autostart;
  final Future<void> Function(BuildContext) onAppearance;

  @override
  State<_Library> createState() => _LibraryState();
}

class _LibraryState extends State<_Library> {
  final _store = DeviceStore();
  final _session = Session();
  late final _host = widget.desktop ? HostRuntime() : null;
  List<Device>? _devices;
  Object? _loadError;
  Future<void> _saveQueue = Future.value();
  DesktopLifecycle? _desktop;

  @override
  void initState() {
    super.initState();
    final host = _host;
    if (host != null) {
      _desktop = DesktopLifecycle(host, () => context);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(
            _desktop!.initialize().catchError((Object error) {
              if (mounted) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text('后台运行初始化失败：$error')));
              }
            }),
          );
        }
      });
      if (Platform.isLinux && !widget.autostart) {
        unawaited(
          AutoStart.repairLinuxEntry().catchError((Object error) {
            _startupError('修复开机自启失败：$error');
          }),
        );
      }
      unawaited(_maybeAutoStartHost(host));
    }
    _load();
  }

  void _startupError(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _maybeAutoStartHost(HostRuntime host) async {
    try {
      if (!widget.autostart && !(await HostSettings.load()).autoStartHost) {
        return;
      }
      if (mounted) await host.start();
    } catch (error) {
      _startupError('自动开启被控失败：${host.lastError ?? error}');
    }
  }

  @override
  void dispose() {
    _desktop?.dispose();
    _host?.dispose();
    super.dispose();
  }

  Future<void> _openSettings() async {
    try {
      final settings = await StreamSettings.load();
      if (!mounted) return;
      await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => StreamSettingsDialog(initial: settings),
      );
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('暂时无法读取串流设置')));
      }
    }
  }

  Future<void> _load() async {
    try {
      final devices = await _store.load();
      if (mounted) {
        setState(() {
          _devices = devices;
          _loadError = null;
        });
        if (_store.hasSkippedRecords) {
          _startupError('已跳过无效或重复的设备记录，下次保存前会备份原始列表。');
        }
      }
    } catch (error) {
      if (mounted) setState(() => _loadError = error);
    }
  }

  Future<void> _mutateDevices(
    List<Device> Function(List<Device> current) transform,
  ) {
    final task = _saveQueue.then((_) async {
      final current = _devices ?? const <Device>[];
      final next = transform(current);
      if (identical(current, next)) return;
      await _store.save(next);
      if (mounted) setState(() => _devices = next);
    });
    _saveQueue = task.catchError((_) {});
    return task;
  }

  Future<Device?> _updateDevice(String key, DeviceChange change) async {
    Device? result;
    await _mutateDevices((current) {
      final index = current.indexWhere((d) => d.targetKey == key);
      if (index == -1) return current;
      // Apply just this edit after all earlier saves, including background probes.
      final updated = change(current[index]);
      result = updated;
      if (identical(current[index], updated)) return current;
      if (key != updated.targetKey &&
          current.any((d) => d.targetKey == updated.targetKey)) {
        throw const FormatException('目标地址与端口已存在');
      }
      return [...current]..[index] = updated;
    });
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final devices = _devices;
    if (devices == null) {
      return Scaffold(
        body: Center(
          child: _loadError == null
              ? const CircularProgressIndicator()
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('暂时无法读取本机设备列表'),
                    TextButton(onPressed: _load, child: const Text('重试')),
                  ],
                ),
        ),
      );
    }
    return DeviceHome(
      devices: devices,
      onAdd: (device) => _mutateDevices((current) {
        if (current.any((d) => d.targetKey == device.targetKey)) {
          throw const FormatException('该设备已添加');
        }
        return [...current, device];
      }),
      onUpdate: _updateDevice,
      onRemove: (device) => _mutateDevices(
        (current) =>
            current.where((d) => d.targetKey != device.targetKey).toList(),
      ),
      onConnect:
          (
            device, {
            required appName,
            required viewOnly,
            required onStreamingChanged,
          }) => _session.connect(
            Navigator.of(context),
            device,
            appName: appName,
            viewOnly: viewOnly,
            onStreamingChanged: onStreamingChanged,
          ),
      onSettings: _openSettings,
      onAppearance: () => widget.onAppearance(context),
      onInstallUpdate: kReleaseMode ? _desktop?.installUpdate : null,
      hostStatus: _host,
      hostEnabled: () => _host?.running ?? false,
      onHost: switch (_host) {
        final HostRuntime host => () => Navigator.of(context).push<void>(
          MaterialPageRoute(builder: (_) => HostPage(runtime: host)),
        ),
        null => null,
      },
    );
  }
}
