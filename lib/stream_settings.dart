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
  final _form = GlobalKey<FormState>();
  late final _bitrateInput = TextEditingController(
    text: '${widget.initial.bitrate}',
  );
  late var _size = (widget.initial.width, widget.initial.height);
  late var _fps = widget.initial.fps;
  late var _bitrate = widget.initial.bitrate;
  static const _custom = 0;
  late var _quality = StreamSettings.presets.containsKey(widget.initial.bitrate)
      ? widget.initial.bitrate
      : _custom;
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
    final chosenBitrate = _quality == _custom
        ? int.parse(_bitrateInput.text.trim())
        : _quality;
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
                  style: context.sectionHeading,
                ),
              Text(
                _isPerDevice
                    ? (widget.hasDeviceOverride
                          ? '此设备使用独立设置，更改将在下次连接时生效。'
                          : '当前跟随全局设置，保存后仅对此设备生效。')
                    : '适用于所有未单独设置的设备，下次连接时生效。',
                style: context.caption,
              ),
              _section('画面'),
              _choice(
                '分辨率',
                _size,
                {
                  for (final (w, h) in StreamSettings.sizes)
                    (w, h): '$w × $h  (${h == 2160 ? '4K' : '${h}p'})',
                },
                (v) => _size = v,
                compactLabel: (size) => '${size.$1} × ${size.$2}',
              ),
              _choice('帧率', _fps, {
                for (final rate in StreamSettings.rates) rate: '$rate fps',
              }, (v) => _fps = v),
              _choice('画质与码率', _quality, {
                for (final entry in StreamSettings.presets.entries)
                  entry.key: '${entry.value}  ${entry.key ~/ 1000} Mbps',
                _custom: '自定义码率',
              }, (v) => _quality = v),
              if (_quality == _custom) _bitrateControls(),
              if (!isAndroid) ...[
                _choice('显示模式', _displayMode, {
                  for (final mode in DesktopDisplayMode.values)
                    mode: mode.label,
                }, (v) => _displayMode = v),
                _choice('视频解码器', _videoDecoder, {
                  for (final decoder in DesktopVideoDecoder.values)
                    decoder: decoder.label,
                }, (v) => _videoDecoder = v),
              ] else
                _toggle('拉伸画面铺满全屏', _stretchVideo, (v) => _stretchVideo = v),
              _section('操控'),
              _choice('鼠标模式', _absoluteMouse, {
                true: isAndroid ? '直接触控' : '绝对定位',
                false: isAndroid ? '触控板' : '相对移动',
              }, (v) => _absoluteMouse = v),
              if (isAndroid) ...[
                _choice('指针灵敏度', _pointerSpeed, {
                  0.6: '精细',
                  1.0: '标准',
                  1.5: '快速',
                  if (!StreamSettings.pointerSpeeds.contains(_pointerSpeed))
                    _pointerSpeed: '$_pointerSpeed×',
                }, (v) => _pointerSpeed = v),
                _toggle('默认显示鼠标按键', _mouseKeys, (v) => _mouseKeys = v),
                _toggle('默认显示滚轮条', _scrollStrip, (v) => _scrollStrip = v),
                _toggle(
                  '默认启用虚拟手柄',
                  _virtualController,
                  (v) => _virtualController = v,
                ),
              ],
              _section('声音与诊断'),
              _toggle(
                '被控端静音运行',
                !_playHostAudio,
                (v) => _playHostAudio = !v,
                hint: '仅在当前设备播放声音',
              ),
              _toggle('默认开启串流诊断浮窗', _diagnostics, (v) => _diagnostics = v),
            ],
          ),
        ),
      ),
    );
  }

  Widget _section(String label) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 4),
    child: Row(
      spacing: 12,
      children: [
        Text(label, style: context.sectionHeading),
        const Expanded(child: Divider()),
      ],
    ),
  );

  Widget _choice<T extends Object>(
    String label,
    T value,
    Map<T, String> options,
    ValueChanged<T> change, {
    String Function(T)? compactLabel,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: LayoutBuilder(
      builder: (context, box) {
        final compact =
            box.maxWidth < MediaQuery.textScalerOf(context).scale(320);
        final field = DropdownButtonFormField<T>(
          initialValue: value,
          isExpanded: true,
          borderRadius: AppRadii.control,
          dropdownColor: context.colors.surface,
          style: Theme.of(context).textTheme.bodyMedium,
          decoration: InputDecoration(
            isDense: true,
            contentPadding: EdgeInsets.symmetric(
              horizontal: 12,
              vertical: compact ? 11 : 6,
            ),
            labelText: compact ? label : null,
          ),
          selectedItemBuilder: (_) => [
            for (final entry in options.entries)
              Text(
                compact && compactLabel != null
                    ? compactLabel(entry.key)
                    : entry.value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
          ],
          itemHeight: null,
          items: [
            for (final entry in options.entries)
              DropdownMenuItem(value: entry.key, child: Text(entry.value)),
          ],
          onChanged: _saving
              ? null
              : (v) {
                  if (v != null) setState(() => change(v));
                },
        );
        if (compact) return field;
        return Row(
          children: [
            Expanded(child: Text(label)),
            Expanded(
              flex: 2,
              child: Semantics(label: label, child: field),
            ),
          ],
        );
      },
    ),
  );

  Widget _bitrateControls() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Slider(
        value: _bitrate.toDouble(),
        min: 1000,
        max: 150000,
        divisions: 149,
        label: '${(_bitrate / 1000).toStringAsFixed(1)} Mbps',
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
          labelText: '精确码率（1000–150000）',
          suffixText: 'kbps',
          isDense: true,
        ),
        onChanged: (raw) {
          final parsed = int.tryParse(raw.trim());
          if (parsed != null && parsed >= 1000 && parsed <= 150000) {
            setState(() => _bitrate = parsed);
          }
        },
        validator: (raw) {
          final number = int.tryParse(raw?.trim() ?? '');
          return number == null || number < 1000 || number > 150000
              ? '请输入 1000–150000'
              : null;
        },
      ),
      const SizedBox(height: 8),
    ],
  );

  Widget _toggle(
    String label,
    bool value,
    ValueChanged<bool> change, {
    String? hint,
  }) => CheckboxListTile(
    contentPadding: EdgeInsets.zero,
    controlAffinity: ListTileControlAffinity.leading,
    dense: true,
    title: Text(label, style: const TextStyle(fontSize: 14)),
    subtitle: hint == null ? null : Text(hint, style: context.caption),
    value: value,
    onChanged: _saving ? null : (v) => setState(() => change(v!)),
  );
}
