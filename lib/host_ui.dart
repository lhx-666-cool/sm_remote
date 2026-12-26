import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_theme.dart';
import 'autostart.dart';
import 'host_runtime.dart';
import 'host_settings.dart';
import 'host_settings_ui.dart';

class HostPage extends StatefulWidget {
  const HostPage({required this.runtime, super.key});

  final HostRuntime runtime;

  @override
  State<HostPage> createState() => _HostPageState();
}

class _HostPageState extends State<HostPage> {
  late final Timer _timer;
  List<(String iface, String address)> _addresses = [];
  List<HostPeer> _requests = [];
  List<HostPeer> _clients = [];
  HostSettings _settings = const HostSettings();
  bool _launchOnBoot = false;
  String? _error;
  String? _refreshError;
  bool _busy = true;
  Future<List<List<HostPeer>>>? _refreshing;
  bool _approving = false;
  bool _revoking = false;

  HostRuntime get _host => widget.runtime;

  TextStyle get _detail =>
      TextStyle(color: context.colors.muted, fontSize: 13, height: 1.5);

  RoundedRectangleBorder _panelShape(Color border) => RoundedRectangleBorder(
    borderRadius: AppRadii.card,
    side: BorderSide(color: border),
  );

  ButtonStyle _dangerButton(ColorScheme colors) => FilledButton.styleFrom(
    backgroundColor: colors.error,
    foregroundColor: colors.onError,
  );

  @override
  void initState() {
    super.initState();
    _host.addListener(_onHostChanged);
    unawaited(_readAddresses());
    unawaited(_loadSettings().whenComplete(() {
      if (mounted) setState(() => _busy = false);
    }));
    unawaited(_refresh());
    _timer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!_busy && _host.running) unawaited(_refresh());
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    _host.removeListener(_onHostChanged);
    super.dispose();
  }

  void _onHostChanged() {
    if (!mounted) return;
    setState(() {
      if (!_host.running) {
        _refreshing = null;
        _requests = [];
        _clients = [];
        _refreshError = null;
      }
    });
    if (!_busy && _host.running) unawaited(_refresh());
  }

  Future<void> _loadSettings() async {
    try {
      final loaded = await HostSettings.load();
      if (mounted) setState(() => _settings = loaded);
      final bootEnabled = await AutoStart.isEnabled();
      if (mounted) setState(() => _launchOnBoot = bootEnabled);
    } catch (error) {
      if (mounted) setState(() => _error = '读取启动与被控设置失败：$error');
    }
  }

  Future<void> _toggleAutoStartHost(bool enabled) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final next = _settings.copyWith(autoStartHost: enabled);
      await next.save();
      if (mounted) setState(() => _settings = next);
    } on Exception catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('保存设置失败：$error')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleLaunchOnBoot(bool enabled) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await AutoStart.setEnabled(enabled);
      final actual = await AutoStart.isEnabled();
      if (mounted) setState(() => _launchOnBoot = actual);
      if (actual != enabled) throw StateError('系统启动项未生效');
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('更新开机自启失败：$error')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _readAddresses() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      );
      final addresses = <(String, String)>[];
      final seen = <String>{};
      for (final interface in interfaces) {
        for (final address in interface.addresses) {
          if (!address.isLoopback && seen.add(address.address)) {
            addresses.add((interface.name, address.address));
          }
        }
      }
      addresses.sort((a, b) => a.$2.compareTo(b.$2));
      if (mounted) setState(() => _addresses = addresses);
    } on SocketException {
      if (mounted) setState(() => _addresses = []);
    }
  }

  Future<void> _renameHost() => _action(() async {
    final form = GlobalKey<FormState>();
    var name = _settings.name;
    final running = _host.running;
    final restart = await showDialog<bool>(
      context: context,
      builder: (dialog) {
        void save(bool restart) {
          if (validateAndReveal(form.currentState!)) {
            Navigator.pop(dialog, restart);
          }
        }

        return scrollablePrompt(
          title: const Text('修改被控端名称'),
          content: SizedBox(
            width: 380,
            child: Form(
              key: form,
              child: TextFormField(
                autofocus: true,
                initialValue: name,
                onChanged: (value) => name = value.trim(),
                onFieldSubmitted: (_) => save(false),
                validator: HostSettings.validateText,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                decoration: InputDecoration(
                  labelText: '被控端名称',
                  hintText: HostSettings.defaultName,
                  helperText: running
                      ? '留空恢复默认名称。重启被控后生效，重启会断开当前连接。'
                      : '控制端发现本机时显示的名称，留空恢复默认名称。',
                  helperMaxLines: 6,
                  errorMaxLines: 4,
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('取消'),
            ),
            if (running)
              TextButton(
                onPressed: () => save(true),
                child: const Text('保存并重启被控'),
              ),
            FilledButton(
              onPressed: () => save(false),
              child: Text(running ? '仅保存' : '保存'),
            ),
          ],
        );
      },
    );
    if (!mounted || restart == null) return;
    final changed = name != _settings.name;
    if (changed) {
      final next = _settings.copyWith(name: name);
      await next.save();
      if (!mounted) return;
      setState(() => _settings = next);
    }
    if (restart && _host.running) {
      await _host.stop();
      await _host.start();
    } else if (changed && _host.running) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('名称已保存，重启被控后生效')),
      );
    }
  });

  Future<void> _openSettings() => _action(() async {
    final settings = await HostSettings.load();
    if (!mounted) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            HostSettingsPage(initial: settings, running: _host.running),
      ),
    );
    await _loadSettings();
    if (mounted && saved == true) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已保存，下次开启被控时生效')));
    }
  });

  Future<void> _addQuickApp() => _action(() async {
    final added = await showDialog<HostAppEntry>(
      context: context,
      builder: (_) => _AddHostAppDialog(existing: _settings.quickApps),
    );
    if (added == null || !mounted) return;
    final next = _settings.copyWith(quickApps: [..._settings.quickApps, added]);
    await next.save();
    if (!mounted) return;
    setState(() => _settings = next);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _host.running ? '已添加「${added.name}」，重启被控后生效' : '已添加「${added.name}」',
        ),
      ),
    );
  });

  Future<void> _removeQuickApp(HostAppEntry app) => _action(() async {
    final next = _settings.copyWith(
      quickApps: _settings.quickApps.where((e) => e.name != app.name).toList(),
    );
    await next.save();
    if (mounted) setState(() => _settings = next);
  });

  Future<void> _viewLogs() async {
    final log = await _host.readRecentLog();
    if (!mounted) return;
    var copied = false;
    await showDialog<void>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Sunshine 运行日志'),
          content: SizedBox(
            width: 620,
            height: 380,
            child: SingleChildScrollView(
              reverse: true,
              child: SelectableText(
                log,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: log));
                if (dialogContext.mounted) {
                  setDialogState(() => copied = true);
                }
              },
              child: Text(copied ? '已复制 ✓' : '复制'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('关闭'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _refresh() async {
    if (!_host.running || _refreshing != null) return;
    final refresh = Future.wait([_host.pending(), _host.clients()]);
    _refreshing = refresh;
    try {
      final data = await refresh;
      if (mounted && _refreshing == refresh) {
        setState(() {
          _requests = data[0];
          _clients = data[1];
          _refreshError = null;
        });
      }
    } catch (_) {
      if (mounted && _refreshing == refresh) {
        setState(() => _refreshError = '暂时无法读取配对状态');
      }
    } finally {
      if (_refreshing == refresh) _refreshing = null;
    }
  }

  Future<void> _action(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      // A poll started before this action may still contain revoked or ignored peers.
      _refreshing = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) {
        setState(() => _error = error is StateError ? error.message : '$error');
      }
    } finally {
      if (mounted && _host.running) await _refresh();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _approve(HostPeer peer) async {
    if (_busy || _approving) return;
    _approving = true;
    try {
      final result = await showDialog<({String pin, String name})>(
        context: context,
        builder: (_) => _PinDialog(peer: peer),
      );
      if (!mounted || result == null || !_host.running) return;
      await _action(() => _host.approve(peer.id, result.pin, result.name));
    } finally {
      _approving = false;
    }
  }

  Future<void> _cancelPending(HostPeer peer) async {
    if (_busy || !_host.running) return;
    await _action(() => _host.cancelPairing(peer.id));
  }

  Future<void> _revoke(HostPeer peer) async {
    if (_busy || _revoking) return;
    _revoking = true;
    try {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => scrollablePrompt(
          title: const Text('撤销授权？'),
          content: Text('“${peer.name}”下次连接时需要重新配对。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              style: _dangerButton(context.colors),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('撤销'),
            ),
          ],
        ),
      );
      if (mounted && accepted == true && _host.running) {
        await _action(() => _host.revoke(peer.id));
      }
    } finally {
      _revoking = false;
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      foregroundColor: context.colors.onSurface,
      surfaceTintColor: Colors.transparent,
      title: Text('本机被控', style: context.pageHeading),
      actions: [
        IconButton(
          tooltip: '查看运行日志',
          onPressed: _viewLogs,
          icon: const Icon(Icons.article_outlined),
        ),
        const SizedBox(width: 8),
      ],
    ),
    body: SafeArea(
      top: false,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: LayoutBuilder(builder: _dashboard),
        ),
      ),
    ),
  );

  Widget _dashboard(BuildContext context, BoxConstraints constraints) {
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final width = constraints.maxWidth;
    final wide = width >= 840 * scale;
    final compact = width < 380 * scale;
    final side = width < 600 ? 12.0 : 24.0;
    final addresses = _addressPanel(compact: compact);
    final devices = _host.running ? _devicesPanel() : null;
    final apps = _appsPanel(compact: compact);
    final startup = _startupPanel();
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(side, 12, side, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          _overview(horizontal: width >= 680 * scale),
          if ((_error ?? _host.lastError) case final String error)
            _errorPanel(error),
          if (_host.running && _requests.isNotEmpty) _requestsPanel(),
          if (wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 16,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 16,
                    children: [addresses, apps],
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 16,
                    children: [?devices, startup],
                  ),
                ),
              ],
            )
          else ...[addresses, ?devices, startup, apps],
        ],
      ),
    );
  }

  Widget _overview({required bool horizontal}) {
    final colors = context.colors;
    final detail = _detail;
    final running = _host.running;
    final name = running ? _host.displayName : _settings.displayName;
    final statusColor = running ? colors.success : colors.muted;
    final identity = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Tooltip(
                message: name,
                child: Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.pageHeading,
                ),
              ),
            ),
            IconButton(
              tooltip: '修改被控端名称',
              onPressed: _busy ? null : _renameHost,
              icon: const Icon(Icons.edit_outlined, size: 18),
              color: colors.muted,
            ),
          ],
        ),
        Wrap(
          spacing: 12,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: running ? colors.successSoft : colors.surfaceContainerLow,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  Icon(Icons.circle, size: 8, color: statusColor),
                  Text(
                    running ? '运行中' : '已关闭',
                    style: TextStyle(
                      color: statusColor,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            Text('端口 ${running ? _host.port : _settings.port}', style: detail),
          ],
        ),
      ],
    );
    final controls = Wrap(
      spacing: 10,
      runSpacing: 6,
      children: [
        FilledButton.icon(
          style: running ? _dangerButton(colors) : null,
          onPressed: _busy
              ? null
              : () => _action(running ? _host.stop : _host.start),
          icon: Icon(
            running ? Icons.stop_circle_outlined : Icons.play_circle_outline,
          ),
          label: Text(_busy ? '处理中…' : running ? '停止被控' : '开启被控'),
        ),
        OutlinedButton.icon(
          onPressed: _busy ? null : _openSettings,
          icon: const Icon(Icons.tune_rounded),
          label: const Text('被控设置'),
        ),
      ],
    );
    return Material(
      color: colors.surface,
      shape: _panelShape(colors.outlineVariant),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 10, 16, horizontal ? 18 : 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            if (horizontal)
              Row(
                spacing: 16,
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: colors.primaryContainer,
                      borderRadius: AppRadii.card,
                    ),
                    child: Icon(
                      Icons.desktop_windows_outlined,
                      color: colors.primary,
                      size: 28,
                    ),
                  ),
                  Expanded(child: identity),
                  controls,
                ],
              )
            else ...[identity, controls],
            if (_host.privacyActive || _host.clipboardActive)
              Row(
                spacing: 8,
                children: [
                  Icon(Icons.shield_outlined, size: 18, color: colors.primary),
                  Expanded(
                    child: Text(
                      [
                        if (_host.privacyActive) '隐私屏运行中',
                        if (_host.clipboardActive) '正在同步剪贴板',
                      ].join(' · '),
                      style: TextStyle(
                        color: colors.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            Text(
              '开启后，同一局域网内的控制端可自动发现本机或通过 IP 地址连接。首次连接需在此确认四位配对码，退出应用会停止被控。',
              style: detail,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openRecordingSettings() async {
    try {
      if (await launchUrl(
        Uri.parse('x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture'),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } on Exception {
      // The name of the privacy pane varies between macOS releases.
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请手动打开「系统设置 → 隐私与安全性」，搜索「屏幕录制」。')),
      );
    }
  }

  Widget _errorPanel(String error) {
    final colors = context.colors;
    final recordingDenied = error == HostRuntime.screenRecordingDenied;
    return Material(
      color: colors.errorContainer,
      borderRadius: AppRadii.card,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            SelectableText(
              recordingDenied
                  ? 'macOS 未允许当前版本录制屏幕。请在「隐私与安全性」的屏幕录制列表中允许 sm_remote。'
                      '如果更新前已开启，移除旧条目，再点「+」添加当前的 sm_remote.app。'
                      '完全退出 SM 远程并重新打开，再开启被控。'
                  : error,
              style: TextStyle(color: colors.onErrorContainer),
            ),
            if (recordingDenied)
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: colors.onErrorContainer),
                onPressed: _busy ? null : _openRecordingSettings,
                icon: const Icon(Icons.settings_outlined, size: 17),
                label: const Text('打开录屏设置'),
              ),
            if (error.contains('无法监听'))
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: colors.onErrorContainer,
                ),
                onPressed: _busy ? null : _openSettings,
                icon: const Icon(Icons.tune_rounded, size: 17),
                label: const Text('去修改被控端口'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _requestsPanel() {
    final heading = context.sectionHeading;
    final detail = _detail;
    return _panel(
      '待确认配对请求',
      Icons.security_rounded,
      highlight: true,
      rows: [
        for (final peer in _requests)
          OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            overflowAlignment: OverflowBarAlignment.end,
            spacing: 16,
            overflowSpacing: 8,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(peer.name, style: heading),
                  if (peer.address case final String address)
                    Text(address, style: detail),
                ],
              ),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 6,
                children: [
                  TextButton(
                    onPressed: _busy ? null : () => _cancelPending(peer),
                    child: const Text('忽略'),
                  ),
                  FilledButton(
                    onPressed: _busy ? null : () => _approve(peer),
                    child: const Text('输入配对码'),
                  ),
                ],
              ),
            ],
          ),
      ],
    );
  }

  Future<void> _copyAddress(String address) async {
    await Clipboard.setData(ClipboardData(text: address));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('地址已复制')),
      );
    }
  }

  Widget _addressPanel({required bool compact}) {
    final colors = context.colors;
    final detail = _detail;
    final addressStyle = TextStyle(
      color: colors.onSurface,
      fontSize: 17,
      fontWeight: FontWeight.w600,
    );
    return _panel(
      '本机局域网地址',
      Icons.lan_outlined,
      action: IconButton(
        tooltip: '刷新网卡地址',
        onPressed: _readAddresses,
        icon: const Icon(Icons.refresh_rounded, size: 20),
      ),
      rows: [
        if (_addresses.isEmpty) Text('未找到局域网 IPv4 地址', style: detail),
        for (final (iface, address) in _addresses)
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText(address, style: addressStyle),
                    Text(iface, style: detail),
                  ],
                ),
              ),
              if (compact)
                IconButton(
                  tooltip: '复制地址',
                  icon: const Icon(Icons.copy_rounded, size: 19),
                  color: colors.primary,
                  onPressed: () => _copyAddress(address),
                )
              else
                Tooltip(
                  message: '复制地址',
                  child: TextButton.icon(
                    onPressed: () => _copyAddress(address),
                    icon: const Icon(Icons.copy_rounded, size: 17),
                    label: const Text('复制'),
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Widget _devicesPanel() {
    final colors = context.colors;
    return _panel(
      '配对与授权设备',
      Icons.devices_rounded,
      action: IconButton(
        tooltip: '刷新配对状态',
        onPressed: _busy ? null : _refresh,
        icon: const Icon(Icons.refresh_rounded, size: 20),
      ),
      rows: [
        if (_refreshError case final String error)
          Text(error, style: TextStyle(color: colors.onErrorContainer))
        else if (_clients.isEmpty)
          Text(
            _requests.isEmpty ? '等待局域网设备连接并配对' : '暂无已授权设备',
            style: _detail,
          ),
        for (final peer in _clients)
          Row(
            spacing: 10,
            children: [
              Icon(Icons.verified_user_outlined, size: 20, color: colors.success),
              Expanded(child: Text(peer.name)),
              TextButton(
                style: TextButton.styleFrom(foregroundColor: colors.error),
                onPressed: _busy ? null : () => _revoke(peer),
                child: const Text('撤销'),
              ),
            ],
          ),
      ],
    );
  }

  Widget _startupPanel() => _panel(
    '启动与自动化',
    Icons.power_settings_new_rounded,
    rows: [
      if (AutoStart.isSupported)
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('开机自启'),
          subtitle: Text('登录系统时启动 SM 远程并开启本机被控', style: _busy ? null : _detail),
          value: _launchOnBoot,
          onChanged: _busy ? null : _toggleLaunchOnBoot,
        ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('打开应用时自动开启被控'),
        value: _settings.autoStartHost,
        onChanged: _busy ? null : _toggleAutoStartHost,
      ),
    ],
  );

  Widget _appsPanel({required bool compact}) {
    final colors = context.colors;
    final detail = _detail;
    return _panel(
      '快速启动应用',
      Icons.apps_rounded,
      action: compact
          ? IconButton(
              tooltip: '添加应用',
              onPressed: _busy ? null : _addQuickApp,
              icon: const Icon(Icons.add_rounded),
              color: colors.primary,
            )
          : TextButton.icon(
              onPressed: _busy ? null : _addQuickApp,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('添加应用'),
            ),
      rows: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Desktop'),
          subtitle: Text('默认完整桌面，始终可用', style: detail),
        ),
        for (final app in _settings.quickApps)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(app.name),
            subtitle: Tooltip(
              message: app.cmd,
              child: Text(
                app.cmd,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: detail,
              ),
            ),
            trailing: IconButton(
              tooltip: '移除应用',
              onPressed: _busy ? null : () => _removeQuickApp(app),
              icon: const Icon(Icons.delete_outline_rounded, size: 20),
              color: colors.error,
            ),
          ),
      ],
    );
  }

  Widget _panel(
    String title,
    IconData icon, {
    required List<Widget> rows,
    Widget? action,
    bool highlight = false,
  }) {
    final colors = context.colors;
    return Material(
      color: highlight ? colors.primaryContainer : colors.surface,
      shape: _panelShape(
        highlight ? colors.primary.withValues(alpha: .3) : colors.outlineVariant,
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, action == null ? 16 : 8, 16, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              spacing: 8,
              children: [
                Icon(icon, size: 20, color: colors.primary),
                Expanded(child: Text(title, style: context.sectionHeading)),
                ?action,
              ],
            ),
            if (action == null) const SizedBox(height: 8),
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0) Divider(height: 1, color: colors.outlineVariant),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: rows[i],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AddHostAppDialog extends StatefulWidget {
  const _AddHostAppDialog({required this.existing});
  final List<HostAppEntry> existing;

  @override
  State<_AddHostAppDialog> createState() => _AddHostAppDialogState();
}

class _AddHostAppDialogState extends State<_AddHostAppDialog> {
  final _name = TextEditingController();
  final _cmd = TextEditingController();
  final _form = GlobalKey<FormState>();

  @override
  void dispose() {
    _name.dispose();
    _cmd.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final suggestions = HostAppEntry.platformSuggestions();
    return scrollablePrompt(
      title: const Text('添加快速启动应用'),
      content: SizedBox(
        width: 380,
        child: Form(
          key: _form,
          autovalidateMode: AutovalidateMode.onUserInteractionIfError,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '预设推荐（点击填入）',
                style: TextStyle(fontSize: 13, color: context.colors.muted),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final item in suggestions)
                    ActionChip(
                      label: Text(item.name),
                      onPressed: () {
                        _name.text = item.name;
                        _cmd.text = item.cmd;
                      },
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _name,
                decoration: const InputDecoration(
                  labelText: '应用名称',
                  hintText: '例如 Terminal',
                  helperText: '需与控制端的快速启动名称一致',
                  helperMaxLines: 4,
                  errorMaxLines: 4,
                ),
                validator: (value) {
                  final text = value?.trim() ?? '';
                  if (text.isEmpty) return '请输入应用名称';
                  if (text.toLowerCase() == 'desktop') return 'Desktop 为保留名称';
                  if (widget.existing.any(
                    (e) => e.name.toLowerCase() == text.toLowerCase(),
                  )) {
                    return '已存在同名应用';
                  }
                  return HostSettings.validateText(text);
                },
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _cmd,
                decoration: const InputDecoration(
                  labelText: '启动命令',
                  hintText: '例如 konsole 或 wt.exe',
                  errorMaxLines: 4,
                ),
                validator: (value) {
                  final text = value?.trim() ?? '';
                  if (text.isEmpty) return '请输入启动命令';
                  if (RegExp(r'[\x00-\x1f\x7f]').hasMatch(text)) {
                    return '命令不能包含控制字符';
                  }
                  return null;
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            if (validateAndReveal(_form.currentState!)) {
              Navigator.pop(
                context,
                HostAppEntry(name: _name.text.trim(), cmd: _cmd.text.trim()),
              );
            }
          },
          child: const Text('添加'),
        ),
      ],
    );
  }
}

class _PinDialog extends StatefulWidget {
  const _PinDialog({required this.peer});
  final HostPeer peer;
  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends State<_PinDialog> {
  String _pin = '';
  late final TextEditingController _nameController = TextEditingController(
    text: widget.peer.name.trim().toLowerCase() == 'roth'
        ? (widget.peer.address ?? '远程设备')
        : widget.peer.name,
  );

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  String? get _nameError => HostPeer.validateName(_nameController.text);
  bool get _canSubmit => _pin.length == 4 && _nameError == null;

  void _submit() {
    if (!_canSubmit) return;
    Navigator.pop(context, (pin: _pin, name: _nameController.text.trim()));
  }

  @override
  Widget build(BuildContext context) => scrollablePrompt(
    title: const Text('批准配对请求'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '输入“${widget.peer.name}”${widget.peer.address == null ? '' : ' (${widget.peer.address})'}显示的四位配对码。',
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _nameController,
          decoration: InputDecoration(
            labelText: '设备名称',
            hintText: '用于标识此已授权设备',
            errorText: _nameError,
            errorMaxLines: 4,
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 8),
        TextField(
          autofocus: true,
          keyboardType: TextInputType.number,
          maxLength: 4,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(labelText: '四位配对码'),
          onChanged: (pin) => setState(() => _pin = pin),
          onSubmitted: (_) => _submit(),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: _canSubmit ? _submit : null,
        child: const Text('确认配对'),
      ),
    ],
  );
}
