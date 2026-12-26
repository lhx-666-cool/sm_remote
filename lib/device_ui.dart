import 'dart:async';

import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, PlatformException, SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'device.dart';
import 'device_dialogs.dart';
import 'device_illustration.dart';
import 'device_widgets.dart';
import 'stream_settings.dart';
import 'update_ui.dart';
import 'wol.dart';

class DeviceHome extends StatefulWidget {
  const DeviceHome({
    required this.devices,
    required this.onAdd,
    required this.onRemove,
    required this.onConnect,
    this.onUpdate,
    this.onHost,
    this.hostStatus,
    this.onSettings,
    this.themeMode = ThemeMode.system,
    this.onAppearance,
    this.onInstallUpdate,
    this.hostEnabled,
    super.key,
  });

  final List<Device> devices;
  final Future<void> Function(Device) onAdd;
  final Future<Device?> Function(String key, DeviceChange change)? onUpdate;
  final Future<void> Function(Device) onRemove;
  // The future covers the entire session, including toolbar reconnects.
  final Future<void> Function(
    Device device, {
    required String appName,
    required bool viewOnly,
    required ValueChanged<bool> onStreamingChanged,
  })
  onConnect;
  final VoidCallback? onHost;
  final Listenable? hostStatus;
  final bool Function()? hostEnabled;
  final FutureOr<void> Function()? onSettings;
  final ThemeMode themeMode;
  final Future<void> Function(ThemeMode)? onAppearance;
  final DesktopInstaller? onInstallUpdate;

  @override
  State<DeviceHome> createState() => _DeviceHomeState();
}

enum _Action { add, edit, remove, connect, streaming, settings, apps }

enum _DetailCommand { edit, wake, refresh, remove }

typedef _Preference = FutureOr<void> Function();

String _errorMessage(Object error) => switch (error) {
  PlatformException(:final message, :final code) => message ?? code,
  FormatException(:final message) => message,
  _ => error.toString().replaceFirst(RegExp(r'^(Exception|Bad state): '), ''),
};

String _formatLastConnected(int millis) {
  final dt = DateTime.fromMillisecondsSinceEpoch(millis);
  final diff = DateTime.now().difference(dt);
  if (diff.inMinutes < 1) return '刚刚';
  if (diff.inHours < 1) return '${diff.inMinutes} 分钟前';
  if (diff.inHours < 24) return '${diff.inHours} 小时前';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
}

class _DeviceHomeState extends State<DeviceHome> with WidgetsBindingObserver {
  final _health = <String, DeviceHealth>{};
  final _probes = <String, DeviceProbeResult>{};
  final _pending = <String, Object>{};
  final _collapsed = <DeviceHealth>{};
  Timer? _timer;
  String? _selected;
  _Action? _action;
  String? _error;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
    _scheduleRefresh();
  }

  void _scheduleRefresh() {
    _timer?.cancel();
    if (_foreground && widget.devices.isNotEmpty) {
      _timer = Timer.periodic(const Duration(seconds: 45), (_) => _refresh());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) unawaited(_refresh());
    _scheduleRefresh();
  }

  @override
  void didUpdateWidget(DeviceHome oldWidget) {
    super.didUpdateWidget(oldWidget);
    final keys = widget.devices.map((d) => d.targetKey).toSet();
    _health.removeWhere((key, _) => !keys.contains(key));
    _probes.removeWhere((key, _) => !keys.contains(key));
    _pending.removeWhere((key, _) => !keys.contains(key));
    if (_selected != null && !keys.contains(_selected)) {
      _selected = null;
      _error = null;
    }
    if (_foreground) {
      for (final device in widget.devices) {
        if (!_health.containsKey(device.targetKey)) unawaited(_probe(device));
      }
    }
    if (widget.devices.isEmpty != oldWidget.devices.isEmpty) _scheduleRefresh();
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_action == _Action.connect || _action == _Action.streaming) return;
    await Future.wait([for (final device in widget.devices) _probe(device)]);
  }

  Future<void> _probe(Device device) async {
    final key = device.targetKey;
    if (_pending.containsKey(key)) return;
    final token = Object();
    _pending[key] = token;
    _health.putIfAbsent(key, () => DeviceHealth.checking);
    if (mounted) setState(() {});

    DeviceHealth result;
    DeviceProbeResult? details;
    try {
      final probe = await device.probe();
      if (probe.online) {
        details = probe;
        result = DeviceHealth.online;
      } else {
        result = DeviceHealth.offline;
      }
    } on Exception {
      result = DeviceHealth.unknown;
    }
    if (!mounted || _pending[key] != token) return;
    setState(() {
      _health[key] = result;
      if (details != null) {
        _probes[key] = details;
      } else {
        _probes.remove(key);
      }
      _pending.remove(key);
    });
    if (details case final DeviceProbeResult probe) {
      widget.onUpdate
          ?.call(key, (current) => _enrichDevice(current, probe))
          .ignore();
    }
  }

  static Device _enrichDevice(Device device, DeviceProbeResult probe) {
    final inferredOs = device.os == DeviceOs.unknown
        ? DeviceOs.infer(hostname: probe.hostname, gpuType: probe.gpuType)
        : device.os;
    final nextMac = device.macAddress ?? probe.macAddress;
    final nextHostname = probe.hostname ?? device.lastSeenHostname;
    if (inferredOs == device.os &&
        nextMac == device.macAddress &&
        nextHostname == device.lastSeenHostname) {
      return device;
    }
    return device.copyWith(
      os: inferredOs,
      macAddress: nextMac,
      lastSeenHostname: nextHostname,
    );
  }

  Future<void> _runModalAction(
    _Action kind,
    FutureOr<void> Function() task, {
    String? errorPrefix,
  }) async {
    if (_action != null) return;
    setState(() {
      _action = kind;
      if (errorPrefix != null) _error = null;
    });
    try {
      await task();
    } catch (e) {
      if (mounted && errorPrefix != null) {
        setState(() => _error = '$errorPrefix${_errorMessage(e)}');
      }
    } finally {
      if (mounted) setState(() => _action = null);
    }
  }

  void _select(Device device) {
    if (_action != null) return;
    setState(() {
      _selected = device.targetKey;
      _error = null;
    });
  }

  void _back() {
    if (_action != null) return;
    setState(() {
      _selected = null;
      _error = null;
    });
  }

  Future<void> _add() => _runModalAction(_Action.add, () async {
    final added = await showDialog<Device>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AddDeviceDialog(
        exists: (host, port) => widget.devices.any(
          (d) => d.host.toLowerCase() == host.toLowerCase() && d.port == port,
        ),
        onSave: widget.onAdd,
      ),
    );
    if (mounted && added != null) {
      setState(() {
        _selected = added.targetKey;
        _error = null;
      });
    }
  });

  Future<void> _rename(Device device) =>
      _runModalAction(_Action.edit, () async {
        final name = await showDialog<String>(
          context: context,
          builder: (_) => RenameDeviceDialog(device: device),
        );
        if (!mounted || name == null) return;
        if (device.hasCustomName && name == device.name) return;
        await widget.onUpdate!(
          device.targetKey,
          (current) => current.copyWith(name: name),
        );
      }, errorPrefix: '改名失败：');

  Future<void> _edit(Device device) {
    if (widget.onUpdate == null) return Future.value();
    return _runModalAction(_Action.edit, () async {
      final edit = await showDialog<DeviceChange>(
        context: context,
        builder: (_) => EditDeviceDialog(
          device: device,
          exists: (host, port) => widget.devices.any(
            (d) => d.host.toLowerCase() == host.toLowerCase() && d.port == port,
          ),
        ),
      );
      if (edit == null || !mounted) return;
      final edited = await widget.onUpdate!(device.targetKey, edit);
      if (mounted && edited != null && edited.targetKey != device.targetKey) {
        setState(() => _selected = edited.targetKey);
      }
    }, errorPrefix: '保存失败：');
  }

  Future<void> _openDeviceStreamSettings(Device device) =>
      _runModalAction(_Action.settings, () async {
        try {
          final global = await StreamSettings.load();
          if (!mounted) return;
          final initial = device.streamOverride ?? global;
          await showDialog<bool>(
            context: context,
            barrierDismissible: false,
            builder: (_) => StreamSettingsDialog(
              initial: initial,
              deviceName: device.name,
              hasDeviceOverride: device.streamOverride != null,
              onResetToGlobal: widget.onUpdate == null
                  ? null
                  : () => widget.onUpdate!(
                      device.targetKey,
                      (current) => current.copyWith(clearStreamOverride: true),
                    ),
              onSaveOverride: widget.onUpdate == null
                  ? null
                  : (next) => widget.onUpdate!(
                      device.targetKey,
                      (current) => current.copyWith(streamOverride: next),
                    ),
            ),
          );
        } on Exception {
          if (mounted) _showSnackBar('暂时无法读取串流设置');
        }
      });

  Future<void> _addQuickApp(Device device) {
    if (widget.onUpdate == null) return Future.value();
    return _runModalAction(_Action.apps, () async {
      final app = await showDialog<QuickApp>(
        context: context,
        builder: (_) => AddQuickAppDialog(existing: device.quickApps),
      );
      if (app != null && mounted) {
        await widget.onUpdate!(
          device.targetKey,
          (current) => current.copyWith(quickApps: [...current.quickApps, app]),
        );
      }
    }, errorPrefix: '添加快速启动失败：');
  }

  Future<void> _removeQuickApp(Device device, QuickApp app) {
    if (widget.onUpdate == null) return Future.value();
    return _runModalAction(
      _Action.apps,
      () => widget.onUpdate!(
        device.targetKey,
        (current) => current.copyWith(
          quickApps: current.quickApps
              .where((item) => item.name != app.name)
              .toList(),
        ),
      ),
      errorPrefix: '移除快速启动失败：',
    );
  }

  Future<void> _wake(Device device) async {
    final mac = device.macAddress;
    if (mac == null) {
      if (mounted) _showSnackBar('未获取到 MAC 地址，请点击右上角「编辑」填写后再试');
      return;
    }
    try {
      await WakeOnLan.wake(mac, hostHint: device.host);
      if (mounted) _showSnackBar('已向 ${device.name} ($mac) 发送局域网唤醒包');
    } on Exception catch (e) {
      if (mounted) _showSnackBar('发送唤醒包失败：${_errorMessage(e)}');
    }
  }

  Future<void> _remove(Device device) {
    if (_action != null) return Future.value();
    _selected = device.targetKey;
    return _runModalAction(_Action.remove, () async {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('移除设备？'),
          scrollable: true,
          content: Text('将“${device.name}”从本机的设备列表中移除。之后可以通过地址重新添加。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('移除'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      await widget.onRemove(device);
      if (mounted) setState(() => _selected = null);
    }, errorPrefix: '移除失败：');
  }

  Future<void> _connect(
    Device device, {
    bool viewOnly = false,
    String appName = 'Desktop',
  }) async {
    if (_action != null) return;
    setState(() {
      _selected = device.targetKey;
      _action = _Action.connect;
      _error = null;
    });
    var connected = false;
    void onStreamingChanged(bool streaming) {
      if (!mounted) return;
      setState(() {
        _action = streaming ? _Action.streaming : _Action.connect;
        if (streaming) {
          // A pre-connection probe may still return an obsolete offline result.
          _pending.remove(device.targetKey);
          _health[device.targetKey] = DeviceHealth.online;
        }
      });
      if (!streaming || connected) return;
      connected = true;
      final connectedAt = DateTime.now().millisecondsSinceEpoch;
      widget.onUpdate
          ?.call(
            device.targetKey,
            (current) => current.copyWith(lastConnectedAt: connectedAt),
          )
          .ignore();
    }

    try {
      await widget.onConnect(
        device,
        appName: appName,
        viewOnly: viewOnly,
        onStreamingChanged: onStreamingChanged,
      );
    } catch (e) {
      if (mounted) {
        final message = connected ? '串流中断' : '连接失败';
        setState(() => _error = '$message：${_errorMessage(e)}');
      }
    } finally {
      if (mounted) {
        setState(() => _action = null);
        if (_foreground) unawaited(_probe(device));
      }
    }
  }

  void _showSnackBar(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _copyText(String value, String toast) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) _showSnackBar(toast);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final icons = colors.brightness == Brightness.dark
        ? Brightness.light
        : Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarBrightness: colors.brightness,
        statusBarIconBrightness: icons,
        systemNavigationBarColor: colors.surfaceContainerLow,
        systemNavigationBarIconBrightness: icons,
        systemNavigationBarContrastEnforced: false,
      ),
      child: Scaffold(
        backgroundColor: colors.surface,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, box) {
              final width = box.maxWidth;
              final wide =
                  width >= 820 &&
                  width >= MediaQuery.textScalerOf(context).scale(14) * 50;
              final selected = widget.devices
                  .where((d) => d.targetKey == _selected)
                  .firstOrNull;
              final shown =
                  selected ?? (wide ? widget.devices.firstOrNull : null);
              final detailOnly = !wide && selected != null;
              return PopScope<Object?>(
                canPop: _action == null && !detailOnly,
                onPopInvokedWithResult: (didPop, _) {
                  if (!didPop && detailOnly) _back();
                },
                child: Column(
                  children: [
                    if (!detailOnly) _toolbar(width),
                    Expanded(
                      child: widget.devices.isEmpty
                          ? _Welcome(onAdd: _action == null ? _add : null)
                          : wide
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                SizedBox(
                                  width: (width * .28).clamp(282.0, 340.0),
                                  child: _list(shown!.targetKey),
                                ),
                                const VerticalDivider(width: 1),
                                Expanded(child: _detail(shown, true)),
                              ],
                            )
                          : selected == null
                          ? _list(null)
                          : _detail(selected, false),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _toolbar(double width) {
    final colors = context.colors;
    final scale = MediaQuery.textScalerOf(context);
    return Material(
      color: colors.surface,
      shape: Border(bottom: BorderSide(color: colors.outlineVariant)),
      child: Padding(
        padding: EdgeInsets.fromLTRB(width >= 600 ? 20 : 16, 5, 10, 5),
        child: Row(
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (_, box) =>
                    AppBrand(compact: box.maxWidth < 36 + scale.scale(72)),
              ),
            ),
            if (widget.onHost != null) ...[
              _hostButton(showLabel: width >= scale.scale(390)),
              const SizedBox(width: 8),
              const SizedBox(height: 21, child: VerticalDivider(width: 1)),
              const SizedBox(width: 8),
            ],
            if (widget.onSettings != null || widget.onAppearance != null)
              _settingsMenu(),
            IconButton(
              tooltip: '使用帮助',
              onPressed: _action == null ? _showHelp : null,
              icon: const Icon(Icons.help_outline, size: 21),
            ),
          ],
        ),
      ),
    );
  }

  Widget _hostButton({required bool showLabel}) {
    Widget button() {
      final active = widget.hostEnabled?.call() ?? false;
      final label = active ? '被控运行中' : '本机被控';
      final icon = Badge(
        isLabelVisible: active,
        backgroundColor: AppColors.onlineDot,
        child: const Icon(Icons.screen_share_outlined, size: 20),
      );
      final open = _action == null ? widget.onHost : null;
      if (!showLabel) {
        return IconButton(tooltip: label, onPressed: open, icon: icon);
      }
      return TextButton.icon(
        onPressed: open,
        icon: icon,
        label: Text(label),
        style: TextButton.styleFrom(foregroundColor: context.colors.onSurface),
      );
    }

    final status = widget.hostStatus;
    return status == null
        ? button()
        : ListenableBuilder(listenable: status, builder: (_, _) => button());
  }

  Widget _settingsMenu() => PopupMenuButton<_Preference>(
    tooltip: '设置',
    enabled: _action == null,
    offset: const Offset(0, 10),
    icon: const Icon(Icons.settings_outlined, size: 21),
    constraints: const BoxConstraints(minWidth: 196, maxWidth: 300),
    onSelected: (action) => _runModalAction(_Action.settings, action),
    itemBuilder: (context) => [
      if (widget.onSettings case final open?)
        PopupMenuItem(
          value: open,
          child: const Row(
            spacing: 14,
            children: [
              Icon(Icons.tune, size: 18),
              Flexible(child: Text('默认串流设置')),
            ],
          ),
        ),
      if (widget.onAppearance case final change?) ...[
        if (widget.onSettings != null) const PopupMenuDivider(),
        PopupMenuItem(
          enabled: false,
          height: 30,
          child: Text('外观', style: context.caption),
        ),
        for (final (mode, label) in const [
          (ThemeMode.system, '跟随系统'),
          (ThemeMode.light, '浅色模式'),
          (ThemeMode.dark, '暗色模式'),
        ])
          CheckedPopupMenuItem(
            checked: widget.themeMode == mode,
            value: () => change(mode),
            child: Text(label),
          ),
      ],
    ],
  );

  void _showHelp() => showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('使用帮助'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      scrollable: true,
      content: SizedBox(
        width: 440,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('首次连接', style: dialog.sectionHeading),
            const SizedBox(height: 10),
            for (final (index, text) in const [
              '在远程电脑上打开「本机被控」，点击「开启被控」，或启动 Sunshine。',
              '在本机点击「添加设备」，从局域网列表中选择电脑，或输入主机地址和端口。',
              '点击「进入桌面」，在远程电脑的配对请求中输入本机显示的四位配对码。',
            ].indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 26, child: Text('${index + 1}.')),
                    Expanded(child: Text(text)),
                  ],
                ),
              ),
            const Divider(height: 26),
            if (widget.onHost == null) ...[
              Text('触屏操作', style: dialog.sectionHeading),
              const SizedBox(height: 10),
              const Text('双指捏合缩放画面，三指轻点开关键盘。触控板模式下，单指滑动移动指针，双指轻点相当于右键。'),
            ] else ...[
              Text('桌面端快捷键', style: dialog.sectionHeading),
              const SizedBox(height: 8),
              const Text('按住 Ctrl + Alt + Shift，再按下列按键'),
              for (final (key, action) in const [
                ('X', '切换全屏'),
                ('P', '保存截图'),
                ('Q', '断开连接'),
                ('F1 – F12', '切换显示器'),
              ])
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 84,
                        child: Text(
                          key,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      Expanded(child: Text(action)),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () =>
              showUpdateDialog(dialog, installDesktop: widget.onInstallUpdate),
          child: const Text('检查更新'),
        ),
        OutlinedButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('关闭'),
        ),
      ],
    ),
  );

  Widget _list(String? highlighted) {
    final colors = context.colors;
    final devices = widget.devices;
    final groups = <DeviceHealth, List<Device>>{};
    for (final device in devices) {
      final health = _health[device.targetKey] ?? DeviceHealth.checking;
      (groups[health] ??= []).add(device);
    }
    final sections = <Widget>[];
    for (final health in const [
      DeviceHealth.online,
      DeviceHealth.checking,
      DeviceHealth.offline,
      DeviceHealth.unknown,
    ]) {
      final group = groups[health];
      if (group == null) continue;
      final isCollapsed = _collapsed.contains(health);
      sections.add(
        InkWell(
          borderRadius: AppRadii.control,
          onTap: () => setState(() {
            if (isCollapsed) {
              _collapsed.remove(health);
            } else {
              _collapsed.add(health);
            }
          }),
          child: Padding(
            padding: EdgeInsets.fromLTRB(4, sections.isEmpty ? 8 : 15, 4, 8),
            child: Semantics(
              header: true,
              child: Row(
                children: [
                  Icon(
                    isCollapsed ? Icons.chevron_right : Icons.expand_more,
                    size: 18,
                    color: colors.muted,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      '${health.label}设备 ${group.length}',
                      style: context.caption,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      if (!isCollapsed) {
        for (final device in group) {
          sections.add(
            DeviceTile(
              key: ValueKey(device.targetKey),
              device: device,
              health: health,
              probe: _probes[device.targetKey],
              selected: highlighted == device.targetKey,
              onTap: _action == null ? () => _select(device) : null,
            ),
          );
        }
      }
    }
    return Material(
      color: colors.surfaceContainerLow,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 10, 4),
            child: Row(
              children: [
                Expanded(child: Text('我的设备', style: context.sectionHeading)),
                IconButton(
                  tooltip: '刷新设备状态',
                  onPressed: _action == null && _pending.isEmpty
                      ? _refresh
                      : null,
                  icon: const Icon(Icons.refresh, size: 20),
                ),
                IconButton(
                  tooltip: '添加设备',
                  onPressed: _action == null ? _add : null,
                  icon: const Icon(Icons.add, size: 22),
                ),
              ],
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                key: const PageStorageKey<String>('device-library'),
                primary: false,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 24),
                children: sections,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _deviceMenu(Device device) => PopupMenuButton<_DetailCommand>(
    enabled: _action == null,
    tooltip: '设备操作',
    onSelected: (cmd) {
      switch (cmd) {
        case _DetailCommand.edit:
          _edit(device);
        case _DetailCommand.wake:
          _wake(device);
        case _DetailCommand.refresh:
          unawaited(_probe(device));
        case _DetailCommand.remove:
          _remove(device);
      }
    },
    itemBuilder: (_) => [
      if (widget.onUpdate != null)
        const PopupMenuItem(value: _DetailCommand.edit, child: Text('编辑设备信息')),
      const PopupMenuItem(value: _DetailCommand.refresh, child: Text('重新检测状态')),
      const PopupMenuItem(value: _DetailCommand.wake, child: Text('网络唤醒（WoL）')),
      const PopupMenuDivider(),
      PopupMenuItem(
        value: _DetailCommand.remove,
        child: Text('移除设备', style: TextStyle(color: context.colors.error)),
      ),
    ],
    icon: const Icon(Icons.more_horiz, size: 22),
  );

  Widget _connectionHeader(
    Device device,
    DeviceHealth health,
    DeviceProbeResult? probe,
    bool wide,
  ) {
    final busy = _action != null;
    final wake = health != DeviceHealth.online && device.macAddress != null;
    final colors = context.colors;
    final settings = busy ? null : () => _openDeviceStreamSettings(device);
    const compactPadding = EdgeInsets.symmetric(horizontal: 12);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (!wide)
              IconButton(
                tooltip: '返回设备列表',
                onPressed: busy ? null : _back,
                alignment: Alignment.centerLeft,
                padding: EdgeInsets.zero,
                icon: const Icon(Icons.arrow_back),
              ),
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Tooltip(
                      message: device.name,
                      child: Text(
                        device.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.pageHeading.copyWith(
                          fontSize: wide ? 24 : 20,
                        ),
                      ),
                    ),
                  ),
                  if (widget.onUpdate != null)
                    IconButton(
                      tooltip: '修改被控端名称',
                      onPressed: busy ? null : () => _rename(device),
                      icon: Icon(
                        Icons.edit_outlined,
                        size: 17,
                        color: colors.muted,
                      ),
                    ),
                ],
              ),
            ),
            _deviceMenu(device),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            if (!wide) const SizedBox(width: 48),
            Icon(Icons.circle, size: 9, color: health.dot),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                [
                  health.label,
                  if (probe?.latencyMs case final latency?) '$latency ms',
                  device.os.label,
                ].join('  ·  '),
                style: context.caption,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 10,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
              style: wide
                  ? null
                  : FilledButton.styleFrom(padding: compactPadding),
              onPressed: busy ? null : () => _connect(device),
              icon: switch (_action) {
                _Action.connect => const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                _Action.streaming => const Icon(
                  Icons.check_circle_outline,
                  size: 18,
                ),
                _ => const Icon(Icons.desktop_windows_outlined, size: 18),
              },
              label: Text(switch (_action) {
                _Action.connect => '正在连接…',
                _Action.streaming => '已连接',
                _ => '进入桌面',
              }),
            ),
            OutlinedButton.icon(
              style: wide
                  ? null
                  : OutlinedButton.styleFrom(padding: compactPadding),
              onPressed: busy ? null : () => _connect(device, viewOnly: true),
              icon: const Icon(Icons.visibility_outlined, size: 18),
              label: const Text('观看模式'),
            ),
            if (!wide && widget.onUpdate != null)
              IconButton(
                tooltip: '设备串流设置',
                onPressed: settings,
                icon: const Icon(Icons.tune, size: 20),
              ),
            if (wake)
              OutlinedButton.icon(
                onPressed: busy ? null : () => _wake(device),
                icon: const Icon(Icons.power_settings_new, size: 18),
                label: const Text('网络唤醒'),
              ),
            if (wide && widget.onUpdate != null)
              TextButton.icon(
                onPressed: settings,
                icon: const Icon(Icons.tune, size: 18),
                label: const Text('设备串流设置'),
              ),
          ],
        ),
      ],
    );
  }

  Widget _detail(Device device, bool wide) {
    final health = _health[device.targetKey] ?? DeviceHealth.checking;
    final probe = _probes[device.targetKey];
    final streaming = _action == _Action.streaming;
    final busy = _action != null;
    final colors = context.colors;
    final side = wide ? 32.0 : 16.0;
    return ListView(
      primary: false,
      key: PageStorageKey<String>('detail-${device.targetKey}'),
      padding: EdgeInsets.fromLTRB(side, wide ? 20 : 12, side, 32),
      children: [
        _connectionHeader(device, health, probe, wide),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Semantics(
              liveRegion: true,
              child: Material(
                color: colors.errorContainer,
                borderRadius: AppRadii.card,
                child: Padding(
                  padding: const EdgeInsets.all(15),
                  child: SelectableText(
                    _error!,
                    style: TextStyle(color: colors.onErrorContainer),
                  ),
                ),
              ),
            ),
          ),
        const Divider(height: 36),
        Row(
          children: [
            Expanded(child: Text('快速启动', style: context.sectionHeading)),
            if (widget.onUpdate != null)
              TextButton.icon(
                onPressed: busy ? null : () => _addQuickApp(device),
                icon: const Icon(Icons.add, size: 17),
                label: const Text('添加应用'),
              ),
          ],
        ),
        const SizedBox(height: 6),
        if (device.quickApps.isEmpty)
          Text('添加常用应用后，可从这里直接启动。', style: context.caption)
        else
          LayoutBuilder(
            builder: (context, box) {
              const gap = 10.0;
              final scale = MediaQuery.textScalerOf(context);
              final columns = ((box.maxWidth + gap) / (scale.scale(156) + gap))
                  .floor()
                  .clamp(1, device.quickApps.length);
              final width = (box.maxWidth + gap) / columns - gap;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final app in device.quickApps)
                    SizedBox(
                      width: wide
                          ? width.clamp(0, scale.scale(210)).toDouble()
                          : width,
                      child: QuickAppTile(
                        app: app,
                        onTap: busy
                            ? null
                            : () => _connect(device, appName: app.name),
                        onDelete: busy || widget.onUpdate == null
                            ? null
                            : () => _removeQuickApp(device, app),
                      ),
                    ),
                ],
              );
            },
          ),
        const SizedBox(height: 22),
        Row(
          children: [
            Expanded(child: Text('设备信息', style: context.sectionHeading)),
            if (widget.onUpdate != null)
              TextButton.icon(
                onPressed: busy ? null : () => _edit(device),
                icon: const Icon(Icons.edit_outlined, size: 17),
                label: const Text('编辑设备'),
              ),
          ],
        ),
        const Divider(height: 12),
        InfoRow(
          label: '主机地址',
          value: device.displayAddress,
          onCopy: () => _copyText(device.displayAddress, '主机地址已复制'),
        ),
        InfoRow(
          label: '串流配置',
          value: device.streamOverride != null
              ? '独立 · ${device.streamOverride!.summary}'
              : '跟随全局设置',
        ),
        if (streaming || probe != null)
          InfoRow(
            label: '主机状态',
            value: streaming || probe?.busy == true ? '正在串流中' : '空闲 · 可连接',
          ),
        if (device.lastConnectedAt case final int connectedAt)
          InfoRow(label: '上次连接', value: _formatLastConnected(connectedAt)),
        InfoRow(
          label: 'MAC 地址',
          value: device.macAddress ?? '未获取（连接或编辑后支持唤醒）',
          onCopy: device.macAddress == null
              ? null
              : () => _copyText(device.macAddress!, 'MAC 地址已复制'),
        ),
        if (health == DeviceHealth.offline || health == DeviceHealth.unknown)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
            child: Text(
              device.macAddress != null
                  ? '设备当前离线。可尝试点击「网络唤醒」启动电脑，或检查主机网络与 Sunshine 服务。'
                  : '未能确认主机在线。请检查主机地址、网络和 Sunshine 服务，再检测或尝试连接。',
              style: TextStyle(color: colors.muted, height: 1.5, fontSize: 13),
            ),
          ),
      ],
    );
  }
}

class _Welcome extends StatelessWidget {
  const _Welcome({required this.onAdd});

  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 60),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const DeviceIllustration(),
          const SizedBox(height: 22),
          Text('连接远程电脑', style: context.pageHeading),
          const SizedBox(height: 8),
          Text(
            '在局域网中查找电脑，或手动输入主机地址。',
            textAlign: TextAlign.center,
            style: context.caption.copyWith(fontSize: 14),
          ),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add, size: 19),
            label: const Text('添加设备'),
          ),
        ],
      ),
    ),
  );
}
