import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'stream_config.dart';

export 'stream_config.dart';

class StreamSettingsDialog extends StatefulWidget {
  const StreamSettingsDialog({
    required this.initial,
    this.deviceName,
    this.hasDeviceOverride = false,
    this.onResetToGlobal,
    this.onSaveOverride,
    super.key,
  });

  final StreamSettings initial;
  final String? deviceName;
  final bool hasDeviceOverride;
  final Future<void> Function()? onResetToGlobal;
  final Future<void> Function(StreamSettings)? onSaveOverride;

  @override
  State<StreamSettingsDialog> createState() => _StreamSettingsDialogState();
}

class _StreamSettingsDialogState extends State<StreamSettingsDialog> {
  static const _accent = AppColors.accent;
  static const _surface = AppColors.softSurface;
  static const _ink = AppColors.ink;

  final _form = GlobalKey<FormState>();
  late final _bitrateInput = TextEditingController(
    text: '${widget.initial.bitrate}',
  );
  late var _size = (widget.initial.width, widget.initial.height);
  late var _fps = widget.initial.fps;
  late var _bitrate = widget.initial.bitrate;
  late var _presetBitrate =
      StreamSettings.presets.containsKey(widget.initial.bitrate)
      ? widget.initial.bitrate
      : const StreamSettings().bitrate;
  late var _customBitrate = _presetBitrate != widget.initial.bitrate;
  late var _playHostAudio = widget.initial.playHostAudio;
  late var _absoluteMouse = widget.initial.absoluteMouse;
  late var _displayMode = widget.initial.displayMode;
  late var _videoDecoder = widget.initial.videoDecoder;
  late var _stretchVideo = widget.initial.stretchVideo;
  late var _mouseKeys = widget.initial.mouseKeys;
  late var _scrollStrip = widget.initial.scrollStrip;
  late var _virtualController = widget.initial.virtualController;
  late var _pointerSpeed = widget.initial.pointerSpeed;
  late var _diagnostics = widget.initial.diagnostics;
  bool _saving = false;
  String? _error;

  bool get _isPerDevice => widget.onSaveOverride != null;

  @override
  void dispose() {
    _bitrateInput.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !validateAndReveal(_form.currentState!)) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final chosenBitrate = _customBitrate
        ? int.parse(_bitrateInput.text.trim())
        : _presetBitrate;
    final next = StreamSettings(
      width: _size.$1,
      height: _size.$2,
      fps: _fps,
      bitrate: chosenBitrate,
      playHostAudio: _playHostAudio,
      absoluteMouse: _absoluteMouse,
      displayMode: _displayMode,
      videoDecoder: _videoDecoder,
      stretchVideo: _stretchVideo,
      mouseKeys: _mouseKeys,
      scrollStrip: _scrollStrip,
      virtualController: _virtualController,
      pointerSpeed: _pointerSpeed,
      diagnostics: _diagnostics,
    );
    try {
      if (widget.onSaveOverride != null) {
        await widget.onSaveOverride!(next);
      } else {
        await next.save();
      }
      if (mounted) Navigator.of(context).pop(true);
    } on Exception {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '保存失败，请重试';
        });
      }
    }
  }

  Future<void> _resetToGlobal() async {
    if (_saving || widget.onResetToGlobal == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onResetToGlobal!();
      if (mounted) Navigator.of(context).pop(true);
    } on Exception {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '恢复全局配置失败';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isAndroid = Theme.of(context).platform == TargetPlatform.android;
    return PopScope(
      canPop: !_saving,
      child: SettingsDialog(
        icon: Icons.tune_rounded,
        title: _isPerDevice ? '设备串流设置' : '默认串流设置',
        saving: _saving,
        saveLabel: '保存配置',
        onSave: _save,
        error: _error,
        secondaryAction:
            widget.hasDeviceOverride && widget.onResetToGlobal != null
            ? TextButton(
                onPressed: _saving ? null : _resetToGlobal,
                child: const Text('恢复跟随全局'),
              )
            : null,
        child: Form(
          key: _form,
          autovalidateMode: AutovalidateMode.onUserInteractionIfError,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_isPerDevice)
                Text(
                  widget.deviceName ?? '设备',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              Text(
                _isPerDevice
                    ? (widget.hasDeviceOverride
                          ? '当前使用独立配置，下次连接生效。'
                          : '当前跟随全局设置，保存后仅对此设备生效。')
                    : '适用于所有未单独配置的设备。',
                style: AppStyles.caption,
              ),
              const SizedBox(height: 18),
              _label('串流分辨率'),
              SegmentRow<(int, int)>(
                items: [
                  for (final size in StreamSettings.sizes)
                    (
                      size,
                      switch (size) {
                        (1280, 720) => '720p',
                        (1920, 1080) => '1080p',
                        (2560, 1440) => '1440p',
                        (3840, 2160) => '4K',
                        _ => '${size.$1}',
                      },
                    ),
                ],
                selected: _size,
                onSelect: _saving ? null : (v) => setState(() => _size = v),
              ),
              const SizedBox(height: 14),
              _label('帧率'),
              SegmentRow<int>(
                items: [
                  for (final rate in StreamSettings.rates) (rate, '$rate帧'),
                ],
                selected: _fps,
                onSelect: _saving ? null : (v) => setState(() => _fps = v),
              ),
              const SizedBox(height: 14),
              _label('画质与码率'),
              SegmentRow<bool>(
                items: const [(false, '预设画质'), (true, '自定义码率')],
                selected: _customBitrate,
                onSelect: _saving
                    ? null
                    : (v) => setState(() => _customBitrate = v),
              ),
              const SizedBox(height: 8),
              if (!_customBitrate)
                SegmentRow<int>(
                  items: [
                    for (final entry in StreamSettings.presets.entries)
                      (entry.key, '${entry.value}\n${entry.key ~/ 1000}M'),
                  ],
                  selected: _presetBitrate,
                  onSelect: _saving
                      ? null
                      : (v) => setState(() => _presetBitrate = v),
                )
              else
                Container(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                  decoration: BoxDecoration(
                    color: _surface,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Flexible(
                            child: Text(
                              '目标码率',
                              style: TextStyle(
                                color: _ink,
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          Text(
                            '${(_bitrate / 1000).toStringAsFixed(1)} Mbps',
                            style: const TextStyle(
                              color: _accent,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      Slider(
                        value: _bitrate.clamp(1000, 150000).toDouble(),
                        min: 1000,
                        max: 150000,
                        divisions: 149,
                        activeColor: _accent,
                        onChanged: _saving
                            ? null
                            : (v) => setState(() {
                                _bitrate = v.round();
                                _bitrateInput.text = '$_bitrate';
                              }),
                      ),
                      TextFormField(
                        controller: _bitrateInput,
                        enabled: !_saving,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: '精确码率（kbps，1000–150000）',
                          isDense: true,
                          fillColor: AppColors.surface,
                        ),
                        onChanged: (raw) {
                          final parsed = int.tryParse(raw.trim());
                          if (parsed != null &&
                              parsed >= 1000 &&
                              parsed <= 150000) {
                            setState(() => _bitrate = parsed);
                          }
                        },
                        validator: (value) {
                          final number = int.tryParse(value?.trim() ?? '');
                          return number == null ||
                                  number < 1000 ||
                                  number > 150000
                              ? '请输入 1000–150000'
                              : null;
                        },
                      ),
                    ],
                  ),
                ),
              const Divider(height: 36),
              _label('默认操控方式'),
              SegmentRow<bool>(
                items: const [(true, '直接定位 / 触控'), (false, '相对移动 / 触控板')],
                selected: _absoluteMouse,
                onSelect: _saving
                    ? null
                    : (v) => setState(() => _absoluteMouse = v),
              ),
              if (!isAndroid) ...[
                const SizedBox(height: 14),
                _label('桌面窗口显示'),
                SegmentRow<DesktopDisplayMode>(
                  items: [
                    for (final mode in DesktopDisplayMode.values)
                      (mode, mode.label),
                  ],
                  selected: _displayMode,
                  onSelect: _saving
                      ? null
                      : (v) => setState(() => _displayMode = v),
                ),
                const SizedBox(height: 14),
                _label('视频解码器'),
                SegmentRow<DesktopVideoDecoder>(
                  items: [
                    for (final dec in DesktopVideoDecoder.values)
                      (dec, dec.label),
                  ],
                  selected: _videoDecoder,
                  onSelect: _saving
                      ? null
                      : (v) => setState(() => _videoDecoder = v),
                ),
              ] else ...[
                const SizedBox(height: 14),
                _label('触控板指针灵敏度'),
                SegmentRow<double>(
                  items: const [(0.6, '精细 · 慢'), (1.0, '标准'), (1.5, '快速')],
                  selected: _pointerSpeed,
                  onSelect: _saving
                      ? null
                      : (v) => setState(() => _pointerSpeed = v),
                ),
              ],
              const Divider(height: 36),
              _label('声音与会话工具'),
              Material(
                color: _surface,
                borderRadius: BorderRadius.circular(14),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    SwitchListTile(
                      title: const Text(
                        '被控端静音运行',
                        style: TextStyle(fontSize: 14),
                      ),
                      subtitle: const Text(
                        '开启后声音仅在当前设备播放；关闭则被控电脑同时发声',
                        style: TextStyle(fontSize: 12),
                      ),
                      value: !_playHostAudio,
                      onChanged: _saving
                          ? null
                          : (v) => setState(() => _playHostAudio = !v),
                    ),
                    if (isAndroid) ...[
                      const Divider(height: 1, indent: 16, endIndent: 16),
                      SwitchListTile(
                        title: const Text(
                          '默认显示鼠标按键',
                          style: TextStyle(fontSize: 14),
                        ),
                        value: _mouseKeys,
                        onChanged: _saving
                            ? null
                            : (v) => setState(() => _mouseKeys = v),
                      ),
                      const Divider(height: 1, indent: 16, endIndent: 16),
                      SwitchListTile(
                        title: const Text(
                          '默认显示滚轮条',
                          style: TextStyle(fontSize: 14),
                        ),
                        value: _scrollStrip,
                        onChanged: _saving
                            ? null
                            : (v) => setState(() => _scrollStrip = v),
                      ),
                      const Divider(height: 1, indent: 16, endIndent: 16),
                      SwitchListTile(
                        title: const Text(
                          '默认启用虚拟手柄',
                          style: TextStyle(fontSize: 14),
                        ),
                        value: _virtualController,
                        onChanged: _saving
                            ? null
                            : (v) => setState(() => _virtualController = v),
                      ),
                      const Divider(height: 1, indent: 16, endIndent: 16),
                      SwitchListTile(
                        title: const Text(
                          '画面铺满全屏',
                          style: TextStyle(fontSize: 14),
                        ),
                        subtitle: const Text(
                          '拉伸画面填满屏幕，关闭则保持原始宽高比',
                          style: TextStyle(fontSize: 12),
                        ),
                        value: _stretchVideo,
                        onChanged: _saving
                            ? null
                            : (v) => setState(() => _stretchVideo = v),
                      ),
                    ],
                    const Divider(height: 1, indent: 16, endIndent: 16),
                    SwitchListTile(
                      title: const Text(
                        '默认开启串流诊断浮窗',
                        style: TextStyle(fontSize: 14),
                      ),
                      value: _diagnostics,
                      onChanged: _saving
                          ? null
                          : (v) => setState(() => _diagnostics = v),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 7),
    child: Text(
      text,
      style: const TextStyle(
        color: _ink,
        fontSize: 14,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}
