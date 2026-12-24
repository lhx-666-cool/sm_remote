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
    this.hostEnabled,
    super.key,
  });

  final List<Device> devices;
  final Future<void> Function(Device) onAdd;
  final Future<void> Function(Device updated, {String? previousKey})? onUpdate;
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
  final VoidCallback? onSettings;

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
        // Honor subclasses that override isReachable() (e.g. widget tests).
        final fallback = await device.isReachable();
        result = fallback ? DeviceHealth.online : DeviceHealth.offline;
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
    if (details != null && widget.onUpdate != null) {
      final current = widget.devices
          .where((d) => d.targetKey == key)
          .firstOrNull;
      if (current != null) _maybeEnrichDevice(current, details);
    }
  }

  void _maybeEnrichDevice(Device device, DeviceProbeResult probe) {
    final inferredOs = device.os == DeviceOs.unknown
        ? DeviceOs.infer(hostname: probe.hostname, gpuType: probe.gpuType)
        : device.os;
    final nextMac = device.macAddress ?? probe.macAddress;
    final nextHostname = probe.hostname ?? device.lastSeenHostname;
    if (inferredOs != device.os ||
        nextMac != device.macAddress ||
        nextHostname != device.lastSeenHostname) {
      unawaited(
        widget
            .onUpdate!(
              device.copyWith(
                os: inferredOs,
                macAddress: nextMac,
                lastSeenHostname: nextHostname,
              ),
            )
            .catchError((_) {}),
      );
    }
  }

  Future<void> _runModalAction(
    _Action kind,
    Future<void> Function() task, {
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

  Future<void> _rename(Device device) => _runModalAction(_Action.edit, () async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => RenameDeviceDialog(device: device),
    );
    if (!mounted || name == null || name == device.name) return;
    final current = widget.devices
        .where((d) => d.targetKey == device.targetKey)
        .firstOrNull;
    if (current != null) await widget.onUpdate!(current.copyWith(name: name));
  }, errorPrefix: '改名失败：');

  Future<void> _edit(Device device) {
    if (widget.onUpdate == null) return Future.value();
    return _runModalAction(_Action.edit, () async {
      final edited = await showDialog<Device>(
        context: context,
        builder: (_) => EditDeviceDialog(
          device: device,
          exists: (host, port) => widget.devices.any(
            (d) => d.host.toLowerCase() == host.toLowerCase() && d.port == port,
          ),
        ),
      );
      if (edited == null || !mounted) return;
      final oldKey = device.targetKey;
      final newKey = edited.targetKey;
      await widget.onUpdate!(edited, previousKey: oldKey);
      if (mounted && oldKey != newKey) {
        setState(() {
          if (_selected == oldKey) _selected = newKey;
          _health.remove(oldKey);
          _probes.remove(oldKey);
          _pending.remove(oldKey);
        });
        unawaited(_probe(edited));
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
                      device.copyWith(clearStreamOverride: true),
                    ),
              onSaveOverride: widget.onUpdate == null
                  ? null
                  : (next) =>
                        widget.onUpdate!(device.copyWith(streamOverride: next)),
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
          device.copyWith(quickApps: [...device.quickApps, app]),
        );
      }
    }, errorPrefix: '添加快速启动失败：');
  }

  Future<void> _removeQuickApp(Device device, QuickApp app) {
    if (widget.onUpdate == null) return Future.value();
    return _runModalAction(
      _Action.apps,
      () => widget.onUpdate!(
        device.copyWith(
          quickApps: device.quickApps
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
      final latest = widget.devices
          .where((d) => d.targetKey == device.targetKey)
          .firstOrNull;
      if (latest != null && widget.onUpdate != null) {
        unawaited(
          widget
              .onUpdate!(
                latest.copyWith(
                  lastConnectedAt: DateTime.now().millisecondsSinceEpoch,
                ),
              )
              .catchError((_) {}),
        );
      }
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
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarBrightness: Brightness.light,
      statusBarIconBrightness: Brightness.dark,
      systemNavigationBarColor: AppColors.surface,
      systemNavigationBarIconBrightness: Brightness.dark,
      systemNavigationBarContrastEnforced: false,
    ),
    child: Scaffold(
      backgroundColor: AppColors.background,
      body: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= 820;
          final selected = widget.devices
              .where((d) => d.targetKey == _selected)
              .firstOrNull;
          final shown = selected ?? (wide ? widget.devices.firstOrNull : null);
          final detailOnly = !wide && selected != null;
          return PopScope<Object?>(
            canPop: _action == null && !detailOnly,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop && detailOnly) _back();
            },
            child: SafeArea(
              bottom: detailOnly,
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1350),
                  child: wide && shown != null
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(
                              width: (box.maxWidth * .35)
                                  .clamp(310.0, 430.0)
                                  .toDouble(),
                              child: _library(shown.targetKey),
                            ),
                            const VerticalDivider(
                              width: 1,
                              color: AppColors.line,
                            ),
                            Expanded(
                              child: SafeArea(
                                top: false,
                                child: _detail(shown, true),
                              ),
                            ),
                          ],
                        )
                      : selected != null
                      ? ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 620),
                          child: _detail(selected, false),
                        )
                      : _library(null),
                ),
              ),
            ),
          );
        },
      ),
    ),
  );

  Widget _library(String? highlighted) => Column(
    children: [
      Expanded(child: _list(highlighted)),
      Material(
        color: AppColors.surface,
        shape: const Border(top: BorderSide(color: AppColors.line)),
        child: SafeArea(
          top: false,
          child: Row(
            children: [
              const Expanded(
                child: IconCell(
                  icon: Icons.devices_rounded,
                  label: '我的设备',
                  selected: true,
                ),
              ),
              if (widget.onHost != null) Expanded(child: _hostDestination()),
              if (widget.onSettings != null)
                Expanded(
                  child: IconCell(
                    icon: Icons.tune_rounded,
                    label: '串流设置',
                    onTap: _action == null ? widget.onSettings : null,
                  ),
                ),
              Expanded(
                child: IconCell(
                  icon: Icons.help_outline_rounded,
                  label: '使用帮助',
                  onTap: _action == null ? _showHelp : null,
                ),
              ),
            ],
          ),
        ),
      ),
    ],
  );

  Widget _hostDestination() {
    Widget destination() {
      final active = widget.hostEnabled?.call() ?? false;
      return IconCell(
        icon: active ? Icons.screen_share_rounded : Icons.computer_outlined,
        label: active ? '被控运行中' : '本机被控',
        badgeColor: active ? const Color(0xff34c77b) : null,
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
      content: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '1. 开启被控：在电脑端打开 SM 远程的「本机被控」→「开启被控」，或运行 Sunshine。',
            style: TextStyle(height: 1.5),
          ),
          SizedBox(height: 8),
          Text(
            '2. 自动发现或添加：点击右上角「添加设备」自动扫描同一局域网电脑，或手动输入 IP / 主机名。',
            style: TextStyle(height: 1.5),
          ),
          SizedBox(height: 8),
          Text(
            '3. 首次配对：首次连接时在被控电脑的「本机被控」输入屏幕显示的四位配对码即可完成授权。',
            style: TextStyle(height: 1.5),
          ),
          SizedBox(height: 8),
          Text(
            '4. 桌面端串流快捷键：Ctrl+Alt+Shift+X 全屏，P 截屏保存，Q 断开连接，F1~F12 切换主机显示器。',
            style: TextStyle(height: 1.5),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('关闭'),
        ),
      ],
    ),
  );

  Widget _list(String? highlighted) {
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
                    style: const TextStyle(
                      color: AppColors.muted,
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
                    color: AppColors.muted,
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
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            key: const PageStorageKey<String>('device-library'),
            primary: false,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      '可控设备',
                      style: AppStyles.pageHeading,
                      maxLines: 2,
                    ),
                  ),
                  if (devices.isNotEmpty)
                    IconButton(
                      tooltip: '刷新设备状态',
                      onPressed: _action == null && _pending.isEmpty
                          ? () => unawaited(_refresh())
                          : null,
                      icon: const Icon(
                        Icons.refresh_rounded,
                        color: AppColors.ink,
                        size: 20,
                      ),
                    ),
                  const SizedBox(width: 4),
                  Material(
                    color: const Color(0xffe5eaf0),
                    borderRadius: BorderRadius.circular(22),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(22),
                      onTap: _action == null ? _add : null,
                      child: const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.add_rounded,
                              color: AppColors.ink,
                              size: 17,
                            ),
                            SizedBox(width: 4),
                            Text(
                              '添加设备',
                              style: TextStyle(
                                color: AppColors.ink,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (devices.isEmpty) ...[
                const SizedBox(height: 18),
                Material(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(18),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      const AspectRatio(
                        aspectRatio: 2.1,
                        child: DeviceSeascape(),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
                        child: Column(
                          children: [
                            const Text(
                              '还没有可控设备',
                              style: TextStyle(
                                color: AppColors.ink,
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            const Text(
                              '在被控电脑上开启「本机被控」或 Sunshine，点击下方按钮自动发现局域网主机或手动输入地址。',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: AppColors.muted,
                                fontSize: 13,
                                height: 1.5,
                              ),
                            ),
                            const SizedBox(height: 18),
                            FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: AppColors.accent,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 20,
                                  vertical: 12,
                                ),
                              ),
                              onPressed: _action == null ? _add : null,
                              icon: const Icon(Icons.radar_rounded, size: 18),
                              label: const Text('扫描并添加设备'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ] else
                ...sections,
            ],
          ),
        ),
      ),
    );
  }

  Widget _detail(Device device, bool wide) {
    final health = _health[device.targetKey] ?? DeviceHealth.checking;
    final probe = _probes[device.targetKey];
    final connecting = _action == _Action.connect;
    final streaming = _action == _Action.streaming;
    final busy = _action != null;
    final isOnline = health == DeviceHealth.online;
    return ListView(
      primary: false,
      key: PageStorageKey<String>('detail-${device.targetKey}'),
      padding: EdgeInsets.fromLTRB(wide ? 32 : 16, 18, wide ? 32 : 16, 32),
      children: [
        Row(
          children: [
            if (!wide)
              IconButton(
                tooltip: '返回设备列表',
                onPressed: busy ? null : _back,
                color: AppColors.ink,
                iconSize: 20,
                padding: EdgeInsets.zero,
                alignment: Alignment.centerLeft,
                icon: const Icon(Icons.arrow_back_ios_new_rounded),
              ),
            StatusChip(health, latencyMs: probe?.latencyMs),
            const SizedBox(width: 10),
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      device.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppStyles.pageHeading,
                    ),
                  ),
                  if (widget.onUpdate != null)
                    IconButton(
                      tooltip: '修改被控端名称',
                      onPressed: busy ? null : () => _rename(device),
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      color: AppColors.accent,
                    ),
                ],
              ),
            ),
            PopupMenuButton<_DetailCommand>(
              enabled: !busy,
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
                  const PopupMenuItem(
                    value: _DetailCommand.edit,
                    child: Text('编辑设备信息'),
                  ),
                const PopupMenuItem(
                  value: _DetailCommand.refresh,
                  child: Text('重新检测状态'),
                ),
                const PopupMenuItem(
                  value: _DetailCommand.wake,
                  child: Text('网络唤醒（WoL）'),
                ),
                const PopupMenuDivider(),
                const PopupMenuItem(
                  value: _DetailCommand.remove,
                  child: Text(
                    '移除设备',
                    style: TextStyle(color: Color(0xffc93b3b)),
                  ),
                ),
              ],
              icon: const Icon(Icons.more_vert_rounded, color: AppColors.ink),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Material(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(18),
          elevation: 0.5,
          shadowColor: const Color(0x14000000),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              Stack(
                alignment: Alignment.bottomCenter,
                children: [
                  AspectRatio(
                    aspectRatio: wide ? 2.3 : 1.72,
                    child: isOnline || health == DeviceHealth.checking
                        ? const DeviceSeascape()
                        : DevicePlatformCover(os: device.os),
                  ),
                  const Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.transparent, Color(0xd8101c23)],
                          stops: [.52, 1],
                        ),
                      ),
                    ),
                  ),
                  Material(
                    color: Colors.transparent,
                    child: TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(double.infinity, 58),
                        foregroundColor: Colors.white,
                        disabledForegroundColor: Colors.white70,
                        shape: const RoundedRectangleBorder(),
                        textStyle: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onPressed: busy ? null : () => _connect(device),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (connecting) ...[
                            const MiniSpinner(),
                            const SizedBox(width: 8),
                          ],
                          if (streaming) ...[
                            const Icon(Icons.check_circle_outline, size: 20),
                            const SizedBox(width: 8),
                          ],
                          Flexible(
                            child: Text(switch (_action) {
                              _Action.connect => '正在连接…',
                              _Action.streaming => '已连接',
                              _ => '进入桌面',
                            }),
                          ),
                          if (!connecting && !streaming)
                            const Icon(Icons.chevron_right_rounded, size: 20),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    child: IconCell(
                      icon: Icons.ondemand_video_outlined,
                      label: '观看模式',
                      onTap: busy
                          ? null
                          : () => _connect(device, viewOnly: true),
                    ),
                  ),
                  const StripDivider(),
                  Expanded(
                    child: IconCell(
                      icon: Icons.tune_rounded,
                      label: '串流设置',
                      onTap: busy
                          ? null
                          : () => _openDeviceStreamSettings(device),
                    ),
                  ),
                  const StripDivider(),
                  if (!isOnline && device.macAddress != null)
                    Expanded(
                      child: IconCell(
                        icon: Icons.power_settings_new_rounded,
                        label: '网络唤醒',
                        onTap: busy ? null : () => _wake(device),
                      ),
                    )
                  else
                    Expanded(
                      child: IconCell(
                        icon: Icons.refresh_rounded,
                        label: _pending.containsKey(device.targetKey)
                            ? '检测中…'
                            : '检测状态',
                        onTap: busy || _pending.containsKey(device.targetKey)
                            ? null
                            : () => unawaited(_probe(device)),
                      ),
                    ),
                  if (widget.onUpdate != null) ...[
                    const StripDivider(),
                    Expanded(
                      child: IconCell(
                        icon: Icons.edit_outlined,
                        label: '编辑设备',
                        onTap: busy ? null : () => _edit(device),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Semantics(
              liveRegion: true,
              child: Material(
                color: AppColors.dangerBg,
                borderRadius: AppRadii.card,
                child: Padding(
                  padding: const EdgeInsets.all(15),
                  child: SelectableText(
                    _error!,
                    style: const TextStyle(color: AppColors.dangerText),
                  ),
                ),
              ),
            ),
          ),
        const SizedBox(height: 24),
        Row(
          children: [
            const Expanded(
              child: Text(
                '快速启动',
                style: TextStyle(
                  color: AppColors.ink,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (widget.onUpdate != null && device.quickApps.isNotEmpty)
              TextButton.icon(
                onPressed: busy ? null : () => _addQuickApp(device),
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('添加应用'),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (device.quickApps.isEmpty)
          DashedCard(
            onTap: busy || widget.onUpdate == null
                ? null
                : () => _addQuickApp(device),
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 34, horizontal: 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircleAvatar(
                    radius: 22,
                    backgroundColor: Color(0xffe5e9ef),
                    child: Icon(
                      Icons.add_rounded,
                      color: AppColors.muted,
                      size: 24,
                    ),
                  ),
                  SizedBox(height: 10),
                  Text(
                    '添加应用',
                    style: TextStyle(
                      color: AppColors.ink,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  SizedBox(height: 4),
                  Text(
                    '可一键启动远程主机上的指定应用（如终端、浏览器）',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppColors.muted, fontSize: 12),
                  ),
                ],
              ),
            ),
          )
        else
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final app in device.quickApps)
                QuickAppTile(
                  app: app,
                  onTap: busy
                      ? null
                      : () => _connect(device, appName: app.name),
                  onDelete: busy || widget.onUpdate == null
                      ? null
                      : () => _removeQuickApp(device, app),
                ),
              if (widget.onUpdate != null)
                SizedBox(
                  width: 112,
                  height: 92,
                  child: DashedCard(
                    onTap: busy ? null : () => _addQuickApp(device),
                    child: const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.add_rounded,
                            color: AppColors.muted,
                            size: 24,
                          ),
                          SizedBox(height: 4),
                          Text(
                            '添加应用',
                            style: TextStyle(
                              color: AppColors.muted,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        const SizedBox(height: 24),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            '设备信息',
            style: TextStyle(
              color: AppColors.ink,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(height: 10),
        Material(
          color: AppColors.surface,
          borderRadius: AppRadii.card,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Column(
              children: [
                InfoRow(
                  icon: Icons.dns_outlined,
                  label: '主机地址',
                  value: device.displayAddress,
                  onCopy: () => _copyText(device.displayAddress, '主机地址已复制'),
                ),
                const Divider(height: 1, color: AppColors.line),
                InfoRow(
                  icon: deviceOsIcon(device.os),
                  label: '系统类型',
                  value: device.os.label,
                ),
                const Divider(height: 1, color: AppColors.line),
                InfoRow(
                  icon: Icons.tune_rounded,
                  label: '串流配置',
                  value: device.streamOverride != null
                      ? '独立 · ${device.streamOverride!.summary}'
                      : '跟随全局设置',
                ),
                if (streaming || probe != null) ...[
                  const Divider(height: 1, color: AppColors.line),
                  InfoRow(
                    icon: Icons.sensors_rounded,
                    label: '主机状态',
                    value: streaming || probe?.busy == true
                        ? '正在串流中'
                        : '空闲 · 可连接',
                  ),
                ],
                if (device.lastConnectedAt case final int connectedAt) ...[
                  const Divider(height: 1, color: AppColors.line),
                  InfoRow(
                    icon: Icons.history_rounded,
                    label: '上次连接',
                    value: _formatLastConnected(connectedAt),
                  ),
                ],
                const Divider(height: 1, color: AppColors.line),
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
              style: const TextStyle(
                color: AppColors.muted,
                height: 1.5,
                fontSize: 13,
              ),
            ),
          ),
      ],
    );
  }
}
