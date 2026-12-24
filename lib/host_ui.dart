import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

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
  static const _bg = AppColors.background;
  static const _ink = AppColors.ink;
  static const _muted = AppColors.muted;
  static const _accent = AppColors.accent;
  static const _line = AppColors.line;

  late final Timer _timer;
  List<(String iface, String address)> _addresses = [];
  List<HostPeer> _requests = [];
  List<HostPeer> _clients = [];
  HostSettings _settings = const HostSettings();
  bool _launchOnBoot = false;
  String? _error;
  String? _refreshError;
  bool _busy = true;
  bool _refreshing = false;
  bool _approving = false;

  HostRuntime get _host => widget.runtime;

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
          if (form.currentState!.validate()) Navigator.pop(dialog, restart);
        }

        return AlertDialog(
          title: const Text('修改被控端名称'),
          scrollable: true,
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
                  helperMaxLines: 3,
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
    if (!mounted || restart == null || name == _settings.name) return;
    final next = _settings.copyWith(name: name);
    await next.save();
    if (!mounted) return;
    setState(() => _settings = next);
    if (restart && _host.running) {
      await _host.stop();
      await _host.start();
    } else if (_host.running) {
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

  Future<void> _addQuickApp() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final added = await showDialog<HostAppEntry>(
        context: context,
        builder: (_) => _AddHostAppDialog(existing: _settings.quickApps),
      );
      if (added == null || !mounted) return;
      final next = _settings.copyWith(
        quickApps: [..._settings.quickApps, added],
      );
      await next.save();
      if (mounted) {
        setState(() => _settings = next);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _host.running ? '已添加「${added.name}」，重启被控后生效' : '已添加「${added.name}」',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeQuickApp(HostAppEntry app) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final next = _settings.copyWith(
        quickApps: _settings.quickApps.where((e) => e.name != app.name).toList(),
      );
      await next.save();
      if (mounted) {
        setState(() => _settings = next);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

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
    if (!_host.running || _refreshing) return;
    _refreshing = true;
    try {
      final data = await Future.wait([_host.pending(), _host.clients()]);
      if (mounted && _host.running) {
        setState(() {
          _requests = data[0];
          _clients = data[1];
          _refreshError = null;
        });
      }
    } catch (_) {
      if (mounted && _host.running) {
        setState(() => _refreshError = '暂时无法读取配对状态');
      }
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _action(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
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
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('撤销授权？'),
        content: Text('“${peer.name}”下次连接时需要重新配对。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('撤销'),
          ),
        ],
      ),
    );
    if (mounted && accepted == true && _host.running) {
      await _action(() => _host.revoke(peer.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _bg,
        surfaceTintColor: Colors.transparent,
        foregroundColor: _ink,
        title: const Text(
          '本机被控',
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
        ),
        actions: [
          IconButton(
            tooltip: '查看运行日志',
            onPressed: _viewLogs,
            icon: const Icon(Icons.article_outlined),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 32),
            children: [
              Material(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: _host.running
                                  ? const Color(0xff162328)
                                  : const Color(0xffe9eef2),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: _host.running
                                        ? const Color(0xff49df88)
                                        : _muted,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  _host.running ? '运行中' : '已关闭',
                                  style: TextStyle(
                                    color: _host.running ? Colors.white : _muted,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    _settings.displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: _ink,
                                      fontSize: 18,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: '修改被控端名称',
                                  onPressed: _busy ? null : _renameHost,
                                  icon: const Icon(Icons.edit_outlined, size: 18),
                                  color: _accent,
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xffeef3fd),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              '端口 ${_host.running ? _host.port : _settings.port}',
                              style: const TextStyle(
                                color: _accent,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        '开启后同一局域网的控制端可自动发现或通过 IP 地址连接本机。首次连接需在此确认四位配对码，退出应用会停止被控。',
                        style: TextStyle(color: _muted, height: 1.5, fontSize: 13),
                      ),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: _host.running
                                  ? const Color(0xffd9414c)
                                  : _accent,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(11),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 12,
                              ),
                            ),
                            onPressed: _busy
                                ? null
                                : () => _action(
                                    _host.running ? _host.stop : _host.start,
                                  ),
                            icon: Icon(
                              _host.running
                                  ? Icons.stop_circle_outlined
                                  : Icons.play_circle_outline_rounded,
                            ),
                            label: Text(
                              _busy
                                  ? '处理中…'
                                  : _host.running
                                  ? '停止被控'
                                  : '开启被控',
                            ),
                          ),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: _ink,
                              side: const BorderSide(color: _line),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(11),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                            ),
                            onPressed: _busy ? null : _openSettings,
                            icon: const Icon(Icons.tune_rounded),
                            label: const Text('被控设置'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              _sectionHeader('启动与自动化'),
              Material(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                child: Column(
                  children: [
                    if (AutoStart.isSupported) ...[
                      SwitchListTile(
                        title: const Text('开机自启'),
                        subtitle: const Text('登录系统时自动启动 SM 远程并开启本机被控'),
                        value: _launchOnBoot,
                        onChanged: _busy ? null : _toggleLaunchOnBoot,
                      ),
                      const Divider(height: 1, color: _line),
                    ],
                    SwitchListTile(
                      title: const Text('打开应用时自动开启被控'),
                      subtitle: const Text('每次打开 SM 远程后自动启动本机被控服务'),
                      value: _settings.autoStartHost,
                      onChanged: _busy ? null : _toggleAutoStartHost,
                    ),
                  ],
                ),
              ),
              if ((_error ?? _host.lastError) case final String error)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Material(
                    color: const Color(0xffffe9e6),
                    borderRadius: BorderRadius.circular(14),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SelectableText(
                            error,
                            style: const TextStyle(color: Color(0xff903b37)),
                          ),
                          if (error.contains('无法监听'))
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: TextButton.icon(
                                onPressed: _busy ? null : _openSettings,
                                icon: const Icon(Icons.tune_rounded, size: 17),
                                label: const Text('去修改被控端口'),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (_host.running && _requests.isNotEmpty) ...[
                const SizedBox(height: 18),
                Material(
                  color: const Color(0xffeaf1ff),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: const BorderSide(color: Color(0xffbdd2ff)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          children: [
                            Icon(Icons.security_rounded, color: _accent, size: 18),
                            SizedBox(width: 8),
                            Text(
                              '待确认配对请求',
                              style: TextStyle(
                                color: _ink,
                                fontWeight: FontWeight.w700,
                                fontSize: 15,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        for (final peer in _requests)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.devices_rounded, color: _accent),
                            title: Text(peer.name),
                            subtitle: peer.address == null ? null : Text(peer.address!),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                TextButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _cancelPending(peer),
                                  child: const Text('忽略'),
                                ),
                                const SizedBox(width: 4),
                                FilledButton(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: _accent,
                                  ),
                                  onPressed: _busy
                                      ? null
                                      : () => _approve(peer),
                                  child: const Text('输入配对码'),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
              _sectionHeader(
                '本机局域网地址',
                trailing: IconButton(
                  tooltip: '刷新网卡地址',
                  onPressed: _readAddresses,
                  icon: const Icon(Icons.refresh_rounded, size: 19, color: _muted),
                ),
              ),
              Material(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                child: Column(
                  children: [
                    if (_addresses.isEmpty)
                      const ListTile(title: Text('未找到局域网 IPv4 地址')),
                    for (var i = 0; i < _addresses.length; i++) ...[
                      if (i > 0) const Divider(height: 1, color: _line),
                      ListTile(
                        leading: const Icon(Icons.lan_outlined, color: _accent),
                        title: SelectableText(
                          _addresses[i].$2,
                          style: const TextStyle(
                            color: _ink,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          '${_addresses[i].$1} · 端口 ${_host.running ? _host.port : _settings.port}',
                          style: const TextStyle(color: _muted, fontSize: 12),
                        ),
                        trailing: IconButton(
                          tooltip: '复制地址',
                          icon: const Icon(Icons.copy_rounded, size: 18),
                          onPressed: () async {
                            await Clipboard.setData(
                              ClipboardData(text: _addresses[i].$2),
                            );
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('地址已复制')),
                              );
                            }
                          },
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (_host.running) ...[
                _sectionHeader(
                  '配对与授权设备',
                  trailing: IconButton(
                    tooltip: '刷新配对状态',
                    onPressed: _busy ? null : _refresh,
                    icon: const Icon(Icons.refresh_rounded, size: 19, color: _muted),
                  ),
                ),
                Material(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  child: Column(
                    children: [
                      if (_refreshError != null)
                        ListTile(
                          title: Text(
                            _refreshError!,
                            style: const TextStyle(color: Color(0xff903b37)),
                          ),
                        ),
                      if (_requests.isEmpty && _clients.isEmpty)
                        const ListTile(
                          title: Text('暂无配对请求或已授权设备'),
                          subtitle: Text('等待局域网设备连接并配对'),
                        ),
                      for (var i = 0; i < _clients.length; i++) ...[
                        if (i > 0) const Divider(height: 1, color: _line),
                        ListTile(
                          leading: const Icon(
                            Icons.verified_user_outlined,
                            color: Color(0xff2c9e64),
                          ),
                          title: Text(_clients[i].name),
                          trailing: TextButton(
                            onPressed: _busy ? null : () => _revoke(_clients[i]),
                            child: const Text('撤销'),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              _sectionHeader(
                '快速启动应用',
                trailing: TextButton.icon(
                  onPressed: _busy ? null : _addQuickApp,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('添加应用'),
                ),
              ),
              Material(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                child: Column(
                  children: [
                    const ListTile(
                      leading: Icon(Icons.desktop_windows_rounded, color: _accent),
                      title: Text('Desktop（默认完整桌面）'),
                      subtitle: Text('内置默认应用，始终可用'),
                    ),
                    for (final app in _settings.quickApps) ...[
                      const Divider(height: 1, color: _line),
                      ListTile(
                        leading: const Icon(Icons.apps_rounded, color: _ink),
                        title: Text(app.name),
                        subtitle: Text(
                          app.cmd,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: IconButton(
                          tooltip: '移除应用',
                          onPressed: _busy ? null : () => _removeQuickApp(app),
                          icon: const Icon(Icons.delete_outline_rounded),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionHeader(String title, {Widget? trailing}) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 22, 0, 8),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              color: _muted,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        ?trailing,
      ],
    ),
  );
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
    return AlertDialog(
      title: const Text('添加快速启动应用'),
      content: SizedBox(
        width: 380,
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '预设推荐（点击填入）',
                style: TextStyle(fontSize: 12, color: Color(0xff64727e)),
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
                  labelText: '应用名称（需与控制端快速启动名称一致）',
                  hintText: '例如 Terminal',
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
            if (_form.currentState!.validate()) {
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

  bool get _canSubmit {
    final name = _nameController.text.trim();
    return _pin.length == 4 && name.isNotEmpty && name.length <= 64;
  }

  void _submit() {
    if (!_canSubmit) return;
    Navigator.pop(context, (pin: _pin, name: _nameController.text.trim()));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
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
          decoration: const InputDecoration(
            labelText: '设备名称',
            hintText: '用于标识此已授权设备',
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
