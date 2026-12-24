import 'dart:io';

import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'host_settings.dart';

class HostSettingsPage extends StatefulWidget {
  const HostSettingsPage({
    required this.initial,
    required this.running,
    super.key,
  });

  final HostSettings initial;
  final bool running;

  @override
  State<HostSettingsPage> createState() => _HostSettingsPageState();
}

class _HostSettingsPageState extends State<HostSettingsPage> {
  static const _bg = AppColors.background;
  static const _ink = AppColors.ink;
  static const _muted = AppColors.muted;
  static const _accent = AppColors.accent;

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
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _port.dispose();
    _output.dispose();
    _sink.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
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
      _hevc = _av1 = _audio = _keyboard = _mouse = _controller = _encryption =
          true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final captureOptions = HostSettings.captureOptions;
    return PopScope<bool>(
      canPop: !_saving,
      child: Scaffold(
        backgroundColor: _bg,
        appBar: AppBar(
          backgroundColor: _bg,
          surfaceTintColor: Colors.transparent,
          foregroundColor: _ink,
          title: const Text(
            '被控设置',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
          ),
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Form(
              key: _form,
              autovalidateMode: AutovalidateMode.onUserInteraction,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xffeaf1ff),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.info_outline_rounded,
                            size: 18,
                            color: _accent,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              widget.running
                                  ? '保存后不会中断当前会话。停止并重新开启被控后生效。'
                                  : '保存后，下次开启被控时生效。',
                              style: const TextStyle(color: _ink, fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                    ),
                    _section('设备与画面', [
                      _text(
                        '被控端名称',
                        _name,
                        hint: HostSettings.defaultName,
                        help: '控制端发现本机时显示的名称，留空使用默认名称。',
                      ),
                      if (captureOptions.length > 1)
                        _choices(
                          '捕获方式',
                          _capture,
                          captureOptions,
                          (value) => setState(() => _capture = value),
                          help: '不确定时使用自动选择。',
                        ),
                      _text(
                        '首选显示器标识',
                        _output,
                        hint: Platform.isLinux ? '例如 DP-1，留空自动选择' : '留空自动选择',
                        help: '填写 Sunshine 检测到的显示器标识，不是串流分辨率。',
                      ),
                      _choices(
                        '视频编码器',
                        _encoder,
                        HostSettings.encoderOptions,
                        (value) => setState(() => _encoder = value),
                        help: '自动模式会按硬件和驱动选择。',
                      ),
                      _choices('最高视频码率', _limit, {
                        for (final value in HostSettings.bitrateLimits)
                          value: value == 0
                              ? '由控制端设置'
                              : '${value ~/ 1000} Mbps',
                      }, (value) => setState(() => _limit = value)),
                      _toggle(
                        '允许使用 HEVC（H.265）',
                        _hevc,
                        (value) => setState(() => _hevc = value),
                      ),
                      _toggle(
                        '允许使用 AV1',
                        _av1,
                        (value) => setState(() => _av1 = value),
                      ),
                    ]),
                    _section('声音与输入', [
                      _toggle(
                        '向控制端传输声音',
                        _audio,
                        (value) => setState(() => _audio = value),
                      ),
                      if (_audio)
                        _text(
                          '音频设备名称',
                          _sink,
                          hint: '留空使用系统默认设备',
                          help: '只有需要指定音频设备时才填写。',
                        ),
                      _toggle(
                        '允许远程键盘',
                        _keyboard,
                        (value) => setState(() => _keyboard = value),
                      ),
                      _toggle(
                        '允许远程鼠标和触控',
                        _mouse,
                        (value) => setState(() => _mouse = value),
                      ),
                      _toggle(
                        '允许远程手柄',
                        _controller,
                        (value) => setState(() => _controller = value),
                      ),
                    ]),
                    _section('网络与端口', [
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 7),
                        child: TextFormField(
                          controller: _port,
                          enabled: !_saving,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          validator: HostSettings.validatePort,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            labelText: '服务基础端口（默认 ${HostSettings.defaultPort}）',
                            hintText: '${HostSettings.defaultPort}',
                            suffixIcon: TextButton(
                              onPressed: _saving
                                  ? null
                                  : () => setState(
                                      () => _port.text =
                                          '${HostSettings.defaultPort}',
                                    ),
                              child: const Text('恢复默认'),
                            ),
                          ),
                        ),
                      ),
                      Builder(
                        builder: (_) {
                          final parsed = int.tryParse(_port.text.trim());
                          final valid =
                              parsed != null &&
                              parsed >= HostSettings.minPort &&
                              parsed <= HostSettings.maxPort;
                          final p = valid ? parsed : HostSettings.defaultPort;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(
                              '实际占用端口：HTTPS ${p - 5} · HTTP $p · 管理 ${p + 1} · RTSP ${p + 21} · UDP ${p + 9}–${p + 11}'
                              '${p == HostSettings.defaultPort ? '' : '\n修改后请在控制端添加设备时同步填写端口 $p'}',
                              style: const TextStyle(
                                color: _muted,
                                fontSize: 12,
                                height: 1.45,
                              ),
                            ),
                          );
                        },
                      ),
                    ]),
                    _section('安全', [
                      _toggle(
                        '要求加密串流',
                        _encryption,
                        (value) => setState(() => _encryption = value),
                        subtitle: '建议开启。关闭不会撤销已授权设备。',
                      ),
                    ]),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          _error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    const SizedBox(height: 18),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: _saving ? null : _reset,
                          child: const Text('恢复默认值'),
                        ),
                        const SizedBox(width: 12),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: _accent,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          onPressed: _saving ? null : _save,
                          child: Text(_saving ? '保存中…' : '保存设置'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _section(String title, List<Widget> children) => Padding(
    padding: const EdgeInsets.only(top: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Text(
            title,
            style: const TextStyle(
              color: _muted,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _text(
    String label,
    TextEditingController controller, {
    String? hint,
    String? help,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: TextFormField(
      controller: controller,
      enabled: !_saving,
      validator: HostSettings.validateText,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        helperText: help,
        helperMaxLines: 2,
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
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: DropdownButtonFormField<T>(
      key: ValueKey((label, current)),
      initialValue: current,
      isExpanded: true,
      decoration: InputDecoration(labelText: label, helperText: help),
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
    title: Text(title, style: const TextStyle(color: _ink, fontSize: 14)),
    subtitle: subtitle == null
        ? null
        : Text(subtitle, style: const TextStyle(color: _muted, fontSize: 12)),
    value: enabled,
    onChanged: _saving ? null : change,
  );
}
