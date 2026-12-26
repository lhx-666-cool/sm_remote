import 'dart:async';

import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, PlatformException, SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'device.dart';
import 'device_dialogs.dart';
import 'device_seascape.dart';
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
  final FutureOr<void> Function()? onAppearance;
  final DesktopInstaller? onInstallUpdate;

  @override
  State<DeviceHome> createState() => _DeviceHomeState();
}

enum _Action { add, edit, remove, connect, streaming, settings, apps }

enum _DetailCommand { edit, wake, refresh, remove }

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
        systemNavigationBarColor: colors.surface,
        systemNavigationBarIconBrightness: icons,
        systemNavigationBarContrastEnforced: false,
      ),
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: LayoutBuilder(
            builder: (context, box) {
              final width = box.maxWidth.clamp(0.0, 1320.0);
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
                    if (wide) _navigation(horizontal: true),
                    Expanded(
                      child: SafeArea(
                        top: false,
                        bottom: wide || detailOnly,
                        child: Center(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: wide ? 1320 : 640,
                            ),
                            child: widget.devices.isEmpty
                                ? _Welcome(
                                    onAdd: _action == null ? _add : null,
                                    wide: wide,
                                  )
                                : wide
                                ? Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      SizedBox(
                                        width: (box.maxWidth * .34).clamp(
                                          328.0,
                                          416.0,
                                        ),
                                        child: _list(shown!.targetKey),
                                      ),
                                      const VerticalDivider(width: 1),
                                      Expanded(child: _detail(shown, true)),
                                    ],
                                  )
                                : selected != null
                                ? _detail(selected, false)
                                : _list(null),
                          ),
                        ),
                      ),
                    ),
                    if (!wide && !detailOnly) _navigation(horizontal: false),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _navigation({required bool horizontal}) {
    final colors = context.colors;
    final border = BorderSide(color: colors.outlineVariant);
    Widget item(Widget child) => horizontal ? child : Expanded(child: child);
    Widget setting(
      IconData icon,
      String label,
      FutureOr<void> Function() open,
    ) => item(
      IconCell(
        icon: icon,
        label: label,
        horizontal: horizontal,
        onTap: _action == null
            ? () => _runModalAction(_Action.settings, open)
            : null,
      ),
    );
    return Material(
      color: colors.surface,
      shape: Border(
        bottom: horizontal ? border : BorderSide.none,
        top: horizontal ? BorderSide.none : border,
      ),
      child: SafeArea(
        top: false,
        bottom: !horizontal,
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: horizontal ? 1320 : 640),
            child: Padding(
              padding: horizontal
                  ? const EdgeInsets.symmetric(horizontal: 24, vertical: 12)
                  : EdgeInsets.zero,
              child: Row(
                children: [
                  if (horizontal) ...[
                    const AppBrand(),
                    const SizedBox(width: 36),
                  ],
                  item(
                    IconCell(
                      icon: Icons.devices_rounded,
                      label: '我的设备',
                      horizontal: horizontal,
                      selected: true,
                    ),
                  ),
                  if (widget.onHost != null) item(_hostDestination(horizontal)),
                  if (horizontal) const Spacer(),
                  if (widget.onSettings case final openSettings?)
                    setting(
                      Icons.tune_rounded,
                      horizontal ? '默认串流设置' : '串流设置',
                      openSettings,
                    ),
                  if (widget.onAppearance case final openAppearance?)
                    setting(Icons.brightness_6_outlined, '外观', openAppearance),
                  item(
                    IconCell(
                      icon: Icons.help_outline_rounded,
                      label: '使用帮助',
                      horizontal: horizontal,
                      onTap: _action == null ? _showHelp : null,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _hostDestination(bool horizontal) {
    Widget destination() {
      final active = widget.hostEnabled?.call() ?? false;
      return IconCell(
        icon: active ? Icons.screen_share_rounded : Icons.computer_outlined,
        label: active ? '被控运行中' : '本机被控',
        horizontal: horizontal,
        badgeColor: active ? AppColors.onlineDot : null,
        onTap: _action == null ? widget.onHost : null,
      );
    }

    final status = widget.hostStatus;
    return status == null
        ? destination()
        : ListenableBuilder(
            listenable: status,
            builder: (_, _) => destination(),
          );
  }

  void _showHelp() => showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('使用帮助'),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const _ConnectionSteps(),
            const Divider(height: 32),
            if (widget.onHost == null) ...[
              Text('触屏操作', style: dialog.sectionHeading),
              const SizedBox(height: 8),
              const Text('双指捏合缩放画面，三指轻点开关键盘。触控板模式下，单指滑动移动指针，双指轻点相当于右键。'),
            ] else ...[
              Text('桌面端快捷键', style: dialog.sectionHeading),
              const SizedBox(height: 8),
              const Text('按住 Ctrl + Alt + Shift，再按以下按键：'),
              const SizedBox(height: 6),
              const Text('X  切换全屏　　P  截屏保存\nQ  断开连接　　F1 – F12  切换显示器'),
            ],
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () =>
              showUpdateDialog(dialog, installDesktop: widget.onInstallUpdate),
          icon: const Icon(Icons.system_update_alt_rounded),
          label: const Text('检查更新'),
        ),
        TextButton(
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
          borderRadius: BorderRadius.circular(8),
          onTap: () => setState(() {
            if (isCollapsed) {
              _collapsed.remove(health);
            } else {
              _collapsed.add(health);
            }
          }),
          child: Padding(
            padding: EdgeInsets.fromLTRB(4, sections.isEmpty ? 10 : 18, 4, 10),
            child: Semantics(
              header: true,
              child: Row(
                children: [
                  Text(
                    '${health.label}设备 ${group.length}',
                    style: TextStyle(
                      color: colors.muted,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    isCollapsed
                        ? Icons.keyboard_arrow_down_rounded
                        : Icons.keyboard_arrow_up_rounded,
                    size: 18,
                    color: colors.muted,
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
            Padding(
              key: ValueKey(device.targetKey),
              padding: const EdgeInsets.only(bottom: 10),
              child: DeviceTile(
                device: device,
                health: health,
                probe: _probes[device.targetKey],
                selected: highlighted == device.targetKey,
                onTap: _action == null ? () => _select(device) : null,
              ),
            ),
          );
        }
      }
    }
    final wide = highlighted != null;
    final inset = wide ? 22.0 : 16.0;
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(inset, wide ? 20 : 14, inset, 4),
          child: Row(
            children: [
              Expanded(
                child: wide
                    ? Text('可控设备', style: context.pageHeading, maxLines: 2)
                    : Align(
                        alignment: Alignment.centerLeft,
                        child: LayoutBuilder(
                          builder: (context, box) => AppBrand(
                            compact:
                                box.maxWidth <
                                42 + MediaQuery.textScalerOf(context).scale(76),
                          ),
                        ),
                      ),
              ),
              IconButton(
                tooltip: '刷新设备状态',
                onPressed: _action == null && _pending.isEmpty
                    ? _refresh
                    : null,
                icon: const Icon(Icons.refresh_rounded, size: 21),
              ),
              const SizedBox(width: 6),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  minimumSize: const Size(40, 40),
                ),
                onPressed: _action == null ? _add : null,
                icon: const Icon(Icons.add_rounded, size: 19),
                label: const Text('添加设备'),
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
              padding: EdgeInsets.fromLTRB(inset, 0, inset, 24),
              children: sections,
            ),
          ),
        ),
      ],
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
    icon: const CircleAvatar(
      radius: 17,
      backgroundColor: AppColors.badgeDark,
      child: Icon(Icons.more_horiz_rounded, color: Colors.white, size: 21),
    ),
  );

  Widget _connectionCard(
    Device device,
    DeviceHealth health,
    DeviceProbeResult? probe,
    bool wide,
  ) {
    final busy = _action != null;
    final checking = _pending.containsKey(device.targetKey);
    final online = health == DeviceHealth.online;
    final wake = !online && device.macAddress != null;
    final colors = context.colors;
    final dark = colors.brightness == Brightness.dark;
    return Material(
      color: colors.surface,
      shape: context.panel,
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Stack(
            children: [
              Positioned.fill(
                child: online || health == DeviceHealth.checking
                    ? const DeviceSeascape()
                    : DevicePlatformCover(os: device.os),
              ),
              const Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      colors: [
                        Color(0xf3102849),
                        Color(0xcb15385a),
                        Color(0x0715385a),
                      ],
                      stops: [0, .43, .88],
                    ),
                  ),
                ),
              ),
              Material(
                type: MaterialType.transparency,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    wide ? 26 : 16,
                    wide ? 14 : 6,
                    wide ? 16 : 8,
                    wide ? 26 : 18,
                  ),
                  child: Column(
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
                              icon: const Icon(
                                Icons.arrow_back_rounded,
                                color: Colors.white,
                              ),
                            ),
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: StatusChip(
                                health,
                                latencyMs: probe?.latencyMs,
                              ),
                            ),
                          ),
                          _deviceMenu(device),
                        ],
                      ),
                      SizedBox(height: wide ? 12 : 6),
                      FractionallySizedBox(
                        widthFactor: .79,
                        alignment: Alignment.centerLeft,
                        child: Row(
                          children: [
                            Flexible(
                              child: Tooltip(
                                message: device.name,
                                child: Text(
                                  device.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: wide ? 28 : 23,
                                    height: 1.25,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                            if (widget.onUpdate != null)
                              IconButton(
                                tooltip: '修改被控端名称',
                                onPressed: busy ? null : () => _rename(device),
                                icon: const Icon(
                                  Icons.edit_outlined,
                                  size: 18,
                                  color: Colors.white,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 4),
                      FractionallySizedBox(
                        widthFactor: .78,
                        child: Row(
                          children: [
                            Icon(
                              deviceOsIcon(device.os),
                              color: Colors.white,
                              size: 16,
                            ),
                            const SizedBox(width: 7),
                            Flexible(
                              child: Text(
                                '${device.os.label}  ·  ${device.displayAddress}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(height: wide ? 26 : 20),
                      Wrap(
                        spacing: 10,
                        runSpacing: 6,
                        children: [
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: dark
                                  ? colors.primary
                                  : colors.surface,
                              foregroundColor: dark
                                  ? colors.onPrimary
                                  : colors.primary,
                              disabledForegroundColor: dark
                                  ? colors.onPrimary
                                  : colors.onSurface,
                              disabledBackgroundColor: Colors.white70,
                              minimumSize: const Size(0, 46),
                              padding: EdgeInsets.symmetric(
                                horizontal: wide ? 22 : 14,
                              ),
                            ),
                            onPressed: busy ? null : () => _connect(device),
                            icon: switch (_action) {
                              _Action.connect => const SizedBox.square(
                                dimension: 17,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                              _Action.streaming => const Icon(
                                Icons.check_circle_outline,
                                size: 20,
                              ),
                              _ => const Icon(
                                Icons.desktop_windows_outlined,
                                size: 19,
                              ),
                            },
                            label: Text(
                              switch (_action) {
                                _Action.connect => '正在连接…',
                                _Action.streaming => '已连接',
                                _ => '进入桌面',
                              },
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              disabledForegroundColor: Colors.white70,
                              backgroundColor: AppColors.badgeDark,
                              side: const BorderSide(color: Colors.white54),
                              minimumSize: const Size(0, 46),
                              padding: EdgeInsets.symmetric(
                                horizontal: wide ? 18 : 12,
                              ),
                            ),
                            onPressed: busy
                                ? null
                                : () => _connect(device, viewOnly: true),
                            icon: const Icon(
                              Icons.visibility_outlined,
                              size: 19,
                            ),
                            label: const Text('观看模式'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
            child: Row(
              children: [
                Expanded(
                  child: IconCell(
                    icon: Icons.tune_rounded,
                    label: wide ? '设备串流设置' : '串流设置',
                    horizontal: wide,
                    onTap: busy
                        ? null
                        : () => _openDeviceStreamSettings(device),
                  ),
                ),
                const StripDivider(),
                Expanded(
                  child: IconCell(
                    icon: wake
                        ? Icons.power_settings_new_rounded
                        : Icons.refresh_rounded,
                    label: wake
                        ? '网络唤醒'
                        : checking
                        ? '检测中…'
                        : '检测状态',
                    horizontal: wide,
                    onTap: busy
                        ? null
                        : wake
                        ? () => _wake(device)
                        : checking
                        ? null
                        : () => _probe(device),
                  ),
                ),
                if (widget.onUpdate != null) ...[
                  const StripDivider(),
                  Expanded(
                    child: IconCell(
                      icon: Icons.edit_outlined,
                      label: '编辑设备',
                      horizontal: wide,
                      onTap: busy ? null : () => _edit(device),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _detail(Device device, bool wide) {
    final health = _health[device.targetKey] ?? DeviceHealth.checking;
    final probe = _probes[device.targetKey];
    final streaming = _action == _Action.streaming;
    final busy = _action != null;
    final colors = context.colors;
    final panel = context.panel;
    return ListView(
      primary: false,
      key: PageStorageKey<String>('detail-${device.targetKey}'),
      padding: EdgeInsets.fromLTRB(
        wide ? 28 : 16,
        wide ? 24 : 16,
        wide ? 28 : 16,
        32,
      ),
      children: [
        _connectionCard(device, health, probe, wide),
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
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(child: Text('快速启动', style: context.sectionHeading)),
            if (widget.onUpdate != null && device.quickApps.isNotEmpty)
              TextButton.icon(
                onPressed: busy ? null : () => _addQuickApp(device),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('添加应用'),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (device.quickApps.isEmpty)
          Material(
            shape: panel,
            color: colors.surface,
            child: ListTile(
              shape: panel,
              onTap: busy || widget.onUpdate == null
                  ? null
                  : () => _addQuickApp(device),
              leading: CircleAvatar(
                backgroundColor: colors.primaryContainer,
                child: Icon(Icons.add_rounded, color: colors.primary),
              ),
              title: const Text(
                '添加应用',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              subtitle: Text('一键打开远程电脑上的应用', style: context.caption),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
            ),
          )
        else
          LayoutBuilder(
            builder: (context, box) {
              final tileWidth =
                  104 + MediaQuery.textScalerOf(context).scale(68);
              final columns = (box.maxWidth / tileWidth).floor().clamp(1, 4);
              final width = (box.maxWidth - 10 * (columns - 1)) / columns;
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final app in device.quickApps)
                    SizedBox(
                      width: width,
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
        const SizedBox(height: 24),
        Text('设备信息', style: context.sectionHeading),
        const SizedBox(height: 10),
        Material(
          color: colors.surface,
          shape: panel,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Column(
              children: [
                InfoRow(
                  icon: Icons.dns_outlined,
                  label: '主机地址',
                  value: device.displayAddress,
                  onCopy: () => _copyText(device.displayAddress, '主机地址已复制'),
                ),
                const Divider(height: 1),
                InfoRow(
                  icon: deviceOsIcon(device.os),
                  label: '系统类型',
                  value: device.os.label,
                ),
                const Divider(height: 1),
                InfoRow(
                  icon: Icons.tune_rounded,
                  label: '串流配置',
                  value: device.streamOverride != null
                      ? '独立 · ${device.streamOverride!.summary}'
                      : '跟随全局设置',
                ),
                if (streaming || probe != null) ...[
                  const Divider(height: 1),
                  InfoRow(
                    icon: Icons.sensors_rounded,
                    label: '主机状态',
                    value: streaming || probe?.busy == true
                        ? '正在串流中'
                        : '空闲 · 可连接',
                  ),
                ],
                if (device.lastConnectedAt case final int connectedAt) ...[
                  const Divider(height: 1),
                  InfoRow(
                    icon: Icons.history_rounded,
                    label: '上次连接',
                    value: _formatLastConnected(connectedAt),
                  ),
                ],
                const Divider(height: 1),
                InfoRow(
                  icon: Icons.memory_rounded,
                  label: 'MAC 地址',
                  value: device.macAddress ?? '未获取（连接或编辑后支持唤醒）',
                  onCopy: device.macAddress == null
                      ? null
                      : () => _copyText(device.macAddress!, 'MAC 地址已复制'),
                ),
              ],
            ),
          ),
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
  const _Welcome({required this.onAdd, required this.wide});

  final VoidCallback? onAdd;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final surface = context.colors.surface;
    final introduction = Padding(
      padding: EdgeInsets.all(wide ? 36 : 22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: wide
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: [
          Text(
            '连接第一台电脑',
            style: context.pageHeading.copyWith(fontSize: wide ? 28 : 22),
          ),
          const SizedBox(height: 10),
          Text(
            '自动发现同一局域网内的电脑，也可以手动输入 IP 地址或主机名。',
            textAlign: wide ? TextAlign.start : TextAlign.center,
            style: context.caption.copyWith(fontSize: 14),
          ),
          const SizedBox(height: 22),
          FilledButton.icon(
            onPressed: onAdd,
            style: FilledButton.styleFrom(minimumSize: const Size(140, 46)),
            icon: const Icon(Icons.add_rounded, size: 20),
            label: const Text('添加设备'),
          ),
        ],
      ),
    );
    return SingleChildScrollView(
      padding: EdgeInsets.all(wide ? 32 : 16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 940),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!wide)
              const Padding(
                padding: EdgeInsets.only(bottom: 20),
                child: AppBrand(),
              ),
            Material(
              color: surface,
              shape: context.panel,
              clipBehavior: Clip.antiAlias,
              child: wide
                  ? Stack(
                      children: [
                        const Positioned.fill(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: FractionallySizedBox(
                              widthFactor: .64,
                              child: DeviceSeascape(),
                            ),
                          ),
                        ),
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [surface, surface.withValues(alpha: 0)],
                                stops: const [.37, .61],
                              ),
                            ),
                          ),
                        ),
                        FractionallySizedBox(
                          widthFactor: .49,
                          child: introduction,
                        ),
                      ],
                    )
                  : Column(
                      children: [
                        const AspectRatio(
                          aspectRatio: 2.35,
                          child: DeviceSeascape(),
                        ),
                        introduction,
                      ],
                    ),
            ),
            const SizedBox(height: 28),
            Text('首次连接', style: context.sectionHeading),
            const SizedBox(height: 14),
            _ConnectionSteps(horizontal: wide),
          ],
        ),
      ),
    );
  }
}

class _ConnectionSteps extends StatelessWidget {
  const _ConnectionSteps({this.horizontal = false});

  final bool horizontal;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    const steps = [
      ('开启被控', '在电脑上打开「本机被控」，点击「开启被控」，或运行 Sunshine。'),
      ('选择电脑', '点击「添加设备」，选择扫描到的电脑或输入主机地址和端口。'),
      ('确认配对', '点击「进入桌面」，在被控电脑的配对请求中输入四位配对码。'),
    ];
    return Flex(
      direction: horizontal ? Axis.horizontal : Axis.vertical,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: horizontal ? 28 : 18,
      children: [
        for (final (index, step) in steps.indexed)
          Flexible(
            flex: horizontal ? 1 : 0,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  radius: 15,
                  backgroundColor: colors.primaryContainer,
                  foregroundColor: colors.primary,
                  child: Text(
                    '${index + 1}',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        step.$1,
                        style: TextStyle(
                          color: colors.onSurface,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(step.$2, style: context.caption),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
