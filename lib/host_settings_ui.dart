import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'host_settings.dart';
import 'linux_kms.dart';

class HostSettingsPage extends StatefulWidget {
  const HostSettingsPage({
    required this.initial,
    required this.running,
    this.kms = LinuxKms.run,
    super.key,
  });

  final HostSettings initial;
  final bool running;
  final Future<LinuxKms> Function(KmsAction) kms;

  @override
  State<HostSettingsPage> createState() => _HostSettingsPageState();
}

class _HostSettingsPageState extends State<HostSettingsPage> {
  static final _captureOptions = HostSettings.captureOptions;
  static final _encoderOptions = HostSettings.encoderOptions;
  static final _bitrateOptions = {
    for (final value in HostSettings.bitrateLimits)
      value: value == 0 ? '由控制端设置' : '${value ~/ 1000} Mbps',
  };

  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.initial.name);
  late final _port = TextEditingController(text: '${widget.initial.port}');
  late final _output = TextEditingController(text: widget.initial.outputName);
  late final _sink = TextEditingController(text: widget.initial.audioSink);
  late var _capture = widget.initial.capture;
  late var _encoder = widget.initial.encoder;
  late var _limit = widget.initial.maxBitrate;
  late var _hevc = widget.initial.hevc;
  late var _av1 = widget.initial.av1;
  late var _audio = widget.initial.streamAudio;
  late var _keyboard = widget.initial.keyboard;
  late var _mouse = widget.initial.mouse;
  late var _controller = widget.initial.controller;
  late var _encryption = widget.initial.requireEncryption;
  late var _privacy = widget.initial.privacyScreen;
  late var _clipboard = widget.initial.clipboardSync;
  bool _saving = false;
  bool _authorizing = false;
  KmsState? _kms;
  String? _kmsError;
  String? _error;

  bool get _canSave =>
      !_saving && (_capture != 'kms' || _kms == KmsState.ready);

  @override
  void initState() {
    super.initState();
    if (_capture == 'kms') unawaited(_inspectKms());
  }

  Future<void> _inspectKms() async {
    final status = await widget.kms(KmsAction.status);
    if (mounted && _capture == 'kms' && _kms == null) {
      setState(() => _kms = status.state);
    }
  }

  Future<void> _changeKms(KmsAction action) async {
    final remove = action == KmsAction.remove;
    if (remove) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => scrollablePrompt(
          title: const Text('撤销 KMS 授权？'),
          content: const Text('将移除当前账户的 KMS 组件。已保存的 KMS 捕获方式会恢复为自动，配对信息不变。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('撤销'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    setState(() {
      _authorizing = _saving = true;
      _kmsError = null;
    });
    try {
      final status = await widget.kms(action);
      if (!mounted) return;
      setState(() => _kms = status.state);
      if (remove) {
        if (widget.initial.capture == 'kms') {
          await widget.initial.copyWith(capture: '').save();
        }
        if (!mounted) return;
        setState(
          () => _capture = widget.initial.capture == 'kms'
              ? ''
              : widget.initial.capture,
        );
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('已撤销 KMS 授权')));
      }
    } on StateError catch (error) {
      if (mounted) setState(() => _kmsError = error.message);
    } on Exception {
      if (mounted) setState(() => _kmsError = '无法保存捕获方式，请重新选择并保存。');
    } finally {
      if (mounted) setState(() => _authorizing = _saving = false);
    }
  }

  TextStyle get _detail =>
      TextStyle(color: context.colors.muted, fontSize: 13, height: 1.5);

  @override
  void dispose() {
    _name.dispose();
    _port.dispose();
    _output.dispose();
    _sink.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_canSave || !validateAndReveal(_form.currentState!)) return;
    final settings = widget.initial.copyWith(
      name: _name.text.trim(),
      port: int.parse(_port.text.trim()),
      capture: _capture,
      outputName: _output.text.trim(),
      encoder: _encoder,
      maxBitrate: _limit,
      hevc: _hevc,
      av1: _av1,
      streamAudio: _audio,
      audioSink: _sink.text.trim(),
      keyboard: _keyboard,
      mouse: _mouse,
      controller: _controller,
      requireEncryption: _encryption,
      privacyScreen: _privacy,
      clipboardSync: _clipboard,
    );
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await settings.save();
      if (mounted) Navigator.of(context).pop(true);
    } on Exception {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '无法保存被控设置，请重试。';
        });
      }
    }
  }

  void _reset() {
    setState(() {
      _name.clear();
      _port.text = '${HostSettings.defaultPort}';
      _output.clear();
      _sink.clear();
      _capture = _encoder = '';
      _limit = 0;
      _privacy = _clipboard = false;
      _hevc = _av1 = _audio = _keyboard = _mouse = _controller = _encryption =
          true;
    });
  }

  @override
  Widget build(BuildContext context) => PopScope<bool>(
    canPop: !_saving,
    child: Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        foregroundColor: context.colors.onSurface,
        surfaceTintColor: Colors.transparent,
        title: Text('被控设置', style: context.pageHeading),
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1120),
            child: Form(
              key: _form,
              autovalidateMode: AutovalidateMode.onUserInteraction,
              child: LayoutBuilder(builder: _layout),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _layout(BuildContext context, BoxConstraints constraints) {
    final colors = context.colors;
    final width = constraints.maxWidth;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final wide = width >= 840 * scale;
    final side = width < 600 ? 12.0 : 24.0;
    final available = width - 2 * side;
    final columnWidth = wide ? (available - 16) / 2 : available;
    final pinActions = constraints.maxHeight >= 320 * scale;
    final notice = Row(
      spacing: 8,
      children: [
        Icon(Icons.info_outline_rounded, size: 18, color: colors.primary),
        Expanded(
          child: Text(
            widget.running ? '保存后不会中断当前会话。停止并重新开启被控后生效。' : '保存后，下次开启被控时生效。',
            style: _detail,
          ),
        ),
      ],
    );
    final actions = Wrap(
      alignment: WrapAlignment.end,
      spacing: 12,
      runSpacing: 4,
      children: [
        TextButton(
          onPressed: _saving ? null : _reset,
          child: const Text('恢复默认值'),
        ),
        FilledButton(
          onPressed: _canSave ? _save : null,
          child: Text(
            _authorizing
                ? '等待系统授权…'
                : _saving
                ? '保存中…'
                : '保存设置',
          ),
        ),
      ],
    );
    final footer = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        if (_error case final String error)
          Text(error, style: TextStyle(color: colors.onErrorContainer)),
        if (wide)
          Row(
            spacing: 16,
            children: [
              Expanded(child: notice),
              actions,
            ],
          )
        else
          actions,
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(side, 12, side, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: [
                if (!wide) notice,
                Wrap(
                  spacing: 16,
                  runSpacing: 16,
                  children: [
                    SizedBox(
                      width: columnWidth,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 16,
                        children: [
                          _network(compact: columnWidth < 380 * scale),
                          _security(),
                        ],
                      ),
                    ),
                    SizedBox(
                      width: columnWidth,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 16,
                        children: [_video(), _input()],
                      ),
                    ),
                  ],
                ),
                if (!pinActions) footer,
              ],
            ),
          ),
        ),
        if (pinActions)
          Container(
            padding: EdgeInsets.symmetric(horizontal: side, vertical: 12),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: colors.outlineVariant)),
            ),
            child: footer,
          ),
      ],
    );
  }

  Widget _network({required bool compact}) {
    void restorePort() => _port.text = '${HostSettings.defaultPort}';

    return _section('设备与网络', Icons.dns_outlined, [
      _text(
        '被控端名称',
        _name,
        hint: HostSettings.defaultName,
        help: '控制端发现本机时显示的名称，留空使用默认名称。',
      ),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: TextFormField(
          controller: _port,
          enabled: !_saving,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          validator: HostSettings.validatePort,
          decoration: InputDecoration(
            labelText: compact
                ? '服务基础端口'
                : '服务基础端口（默认 ${HostSettings.defaultPort}）',
            hintText: '${HostSettings.defaultPort}',
            errorMaxLines: 4,
            suffixIcon: compact
                ? IconButton(
                    tooltip: '恢复默认端口 ${HostSettings.defaultPort}',
                    onPressed: _saving ? null : restorePort,
                    icon: const Icon(Icons.restore_rounded, size: 20),
                  )
                : TextButton(
                    onPressed: _saving ? null : restorePort,
                    child: const Text('恢复默认'),
                  ),
          ),
        ),
      ),
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: _port,
        builder: (_, value, _) => _ports(value.text),
      ),
    ]);
  }

  Widget _ports(String value) {
    final port = int.tryParse(value.trim());
    if (port == null ||
        port < HostSettings.minPort ||
        port > HostSettings.maxPort) {
      return const SizedBox.shrink();
    }
    return DefaultTextStyle.merge(
      style: _detail,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          const Text('实际占用端口'),
          Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              Text('HTTPS ${port - 5}'),
              Text('HTTP $port'),
              Text('管理 ${port + 1}'),
              Text('RTSP ${port + 21}'),
              Text('UDP ${port + 9}–${port + 11}'),
              if (_privacy || _clipboard) Text('会话工具 TCP ${port + 2}'),
            ],
          ),
          if (port != HostSettings.defaultPort)
            Text(
              '修改后请在控制端添加设备时同步填写端口 $port',
              style: TextStyle(color: context.colors.primary),
            ),
        ],
      ),
    );
  }

  Widget _security() => _section('安全与隐私', Icons.shield_outlined, [
    _toggle(
      '要求加密串流',
      _encryption,
      (value) => setState(() => _encryption = value),
      subtitle: '建议开启。关闭不会撤销已授权设备。',
    ),
    Divider(height: 1, color: context.colors.outlineVariant),
    _toggle(
      '允许隐私屏',
      _privacy,
      (value) => setState(() => _privacy = value),
      subtitle: '允许已配对设备在串流时遮黑本机显示器，断开后恢复。不锁定输入，请先在本机确认显示效果。',
    ),
    Divider(height: 1, color: context.colors.outlineVariant),
    _toggle(
      '允许剪贴板同步',
      _clipboard,
      (value) => setState(() => _clipboard = value),
      subtitle: '允许已配对设备在串流时双向同步新复制的文本，可能包含密码等敏感信息。',
    ),
  ]);

  Widget _kmsControls() {
    final installed =
        _kms == KmsState.ready ||
        _kms == KmsState.outdated ||
        _kms == KmsState.blocked;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        Text(switch (_kms) {
          null => '正在检查 KMS 授权…',
          KmsState.absent => '首次使用需管理员授权。仅为当前账户安装内置 Sunshine，并授予它 CAP_SYS_ADMIN 权限以直接读取显示画面。此权限范围较广，请确认安装包来源可信。',
          KmsState.ready => '当前账户已授权 KMS。保存后，下次开启被控时直接读取显示画面。',
          KmsState.outdated => 'KMS 组件已过期或不完整。请重新授权安装当前版本。',
          KmsState.blocked => '系统限制了 KMS 权限。请检查 /opt 挂载选项和应用沙箱限制。',
          KmsState.unavailable => '无法使用内置 KMS 组件。请检查安装包完整性，或将捕获方式改为自动。',
        }, style: _detail),
        if (_kmsError case final message?)
          Text(message, style: TextStyle(color: context.colors.error)),
        if (installed && widget.running)
          Text('请先关闭被控，再更新或撤销 KMS 授权。', style: _detail)
        else
          Wrap(
            spacing: 8,
            children: [
              if (_kms == KmsState.absent || _kms == KmsState.outdated)
                OutlinedButton.icon(
                  onPressed: _saving
                      ? null
                      : () => _changeKms(KmsAction.install),
                  icon: const Icon(
                    Icons.admin_panel_settings_outlined,
                    size: 18,
                  ),
                  label: Text(
                    _kms == KmsState.outdated ? '更新并授权 KMS' : '安装并授权 KMS',
                  ),
                ),
              if (installed)
                TextButton(
                  onPressed: _saving
                      ? null
                      : () => _changeKms(KmsAction.remove),
                  child: const Text('撤销 KMS 授权'),
                ),
            ],
          ),
      ],
    );
  }

  Widget _video() => _section('画面与编码', Icons.monitor_outlined, [
    if (_captureOptions.length > 1)
      _choices('捕获方式', _capture, _captureOptions, (value) {
        setState(() {
          _capture = value;
          _kms = null;
          _kmsError = null;
        });
        if (value == 'kms') unawaited(_inspectKms());
      }, help: _capture == 'kms' ? null : '不确定时使用自动选择。'),
    if (_capture == 'kms') _kmsControls(),
    _text(
      '首选显示器标识',
      _output,
      hint: Platform.isLinux ? '例如 DP-1，留空自动选择' : '留空自动选择',
      help: '填写 Sunshine 检测到的显示器标识，不是串流分辨率。',
    ),
    _choices(
      '视频编码器',
      _encoder,
      _encoderOptions,
      (value) => setState(() => _encoder = value),
      help: '自动模式会按硬件和驱动选择。',
    ),
    _choices(
      '最高视频码率',
      _limit,
      _bitrateOptions,
      (value) => setState(() => _limit = value),
    ),
    _toggle(
      '允许使用 HEVC（H.265）',
      _hevc,
      (value) => setState(() => _hevc = value),
    ),
    _toggle('允许使用 AV1', _av1, (value) => setState(() => _av1 = value)),
  ]);

  Widget _input() => _section('声音与输入', Icons.volume_up_outlined, [
    _toggle('向控制端传输声音', _audio, (value) => setState(() => _audio = value)),
    if (_audio)
      _text('音频设备名称', _sink, hint: '留空使用系统默认设备', help: '只有需要指定音频设备时才填写。'),
    Divider(height: 1, color: context.colors.outlineVariant),
    _toggle('允许远程键盘', _keyboard, (value) => setState(() => _keyboard = value)),
    _toggle('允许远程鼠标和触控', _mouse, (value) => setState(() => _mouse = value)),
    _toggle(
      '允许远程手柄',
      _controller,
      (value) => setState(() => _controller = value),
    ),
  ]);

  Widget _section(String title, IconData icon, List<Widget> fields) {
    final colors = context.colors;
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.card,
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              spacing: 8,
              children: [
                Icon(icon, size: 20, color: colors.primary),
                Expanded(child: Text(title, style: context.sectionHeading)),
              ],
            ),
            const SizedBox(height: 10),
            ...fields,
          ],
        ),
      ),
    );
  }

  Widget _text(
    String label,
    TextEditingController controller, {
    String? hint,
    String? help,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: TextFormField(
      controller: controller,
      enabled: !_saving,
      validator: HostSettings.validateText,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        helperText: help,
        helperMaxLines: 5,
        errorMaxLines: 4,
      ),
    ),
  );

  Widget _choices<T>(
    String label,
    T current,
    Map<T, String> options,
    ValueChanged<T> update, {
    String? help,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: DropdownButtonFormField<T>(
      key: ValueKey((label, current)),
      initialValue: current,
      isExpanded: true,
      borderRadius: AppRadii.card,
      decoration: InputDecoration(
        labelText: label,
        helperText: help,
        helperMaxLines: 4,
      ),
      selectedItemBuilder: (_) => [
        for (final name in options.values)
          Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
      ],
      items: [
        for (final pair in options.entries)
          DropdownMenuItem<T>(value: pair.key, child: Text(pair.value)),
      ],
      onChanged: _saving
          ? null
          : (value) {
              if (value != null) update(value);
            },
    ),
  );

  Widget _toggle(
    String title,
    bool enabled,
    ValueChanged<bool> change, {
    String? subtitle,
  }) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(title, style: const TextStyle(fontSize: 15)),
    subtitle: subtitle == null
        ? null
        : Text(subtitle, style: _saving ? null : _detail),
    value: enabled,
    onChanged: _saving ? null : change,
  );
}
