import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

enum DesktopDisplayMode {
  windowed('windowed', '窗口模式'),
  borderless('borderless', '无边框全屏'),
  fullscreen('fullscreen', '独占全屏');

  const DesktopDisplayMode(this.cliValue, this.label);
  final String cliValue;
  final String label;

  static DesktopDisplayMode fromString(String? value) =>
      values.firstWhere((e) => e.cliValue == value, orElse: () => windowed);
}

enum DesktopVideoDecoder {
  auto('auto', '自动'),
  hardware('hardware', '硬件解码'),
  software('software', '软件解码');

  const DesktopVideoDecoder(this.cliValue, this.label);
  final String cliValue;
  final String label;

  static DesktopVideoDecoder fromString(String? value) =>
      values.firstWhere((e) => e.cliValue == value, orElse: () => auto);
}

class StreamSettings {
  const StreamSettings({
    this.width = 1920,
    this.height = 1080,
    this.fps = 60,
    this.bitrate = 8000,
    this.playHostAudio = false,
    this.absoluteMouse = true,
    this.displayMode = DesktopDisplayMode.windowed,
    this.videoDecoder = DesktopVideoDecoder.auto,
    this.stretchVideo = false,
    this.mouseKeys = true,
    this.scrollStrip = true,
    this.virtualController = false,
    this.pointerSpeed = 1.0,
    this.diagnostics = false,
  });

  final int width;
  final int height;
  final int fps;
  final int bitrate;
  final bool playHostAudio;
  final bool absoluteMouse;
  final DesktopDisplayMode displayMode;
  final DesktopVideoDecoder videoDecoder;
  final bool stretchVideo;
  final bool mouseKeys;
  final bool scrollStrip;
  final bool virtualController;
  final double pointerSpeed;
  final bool diagnostics;

  static final _store = SharedPreferencesAsync();
  static const _legacyKey = 'sm_remote.stream.v1';
  static const _key = 'sm_remote.stream.v2';

  static const sizes = [
    (1280, 720),
    (1920, 1080),
    (2560, 1440),
    (3840, 2160),
  ];
  static const rates = [30, 60, 90, 120, 144];
  static const presets = {
    4000: '流畅',
    8000: '高清',
    14000: '超清',
    30000: '原画',
  };
  static const pointerSpeeds = [0.6, 1.0, 1.5];

  String get resolutionLabel => switch ((width, height)) {
    (1280, 720) => '720p',
    (1920, 1080) => '1080p',
    (2560, 1440) => '1440p',
    (3840, 2160) => '4K',
    _ => '$width×$height',
  };

  String get summary =>
      '$resolutionLabel · ${fps}fps · ${(bitrate / 1000).toStringAsFixed(bitrate % 1000 == 0 ? 0 : 1)}Mbps';

  Map<String, Object> get options => {
    'width': width,
    'height': height,
    'fps': fps,
    'bitrate': bitrate,
    'playHostAudio': playHostAudio,
    'absoluteMouse': absoluteMouse,
    'stretchVideo': stretchVideo,
    'mouseKeys': mouseKeys,
    'scrollStrip': scrollStrip,
    'virtualController': virtualController,
    'pointerSpeed': pointerSpeed,
    'diagnostics': diagnostics,
  };

  StreamSettings copyWith({
    int? width,
    int? height,
    int? fps,
    int? bitrate,
    bool? playHostAudio,
    bool? absoluteMouse,
    DesktopDisplayMode? displayMode,
    DesktopVideoDecoder? videoDecoder,
    bool? stretchVideo,
    bool? mouseKeys,
    bool? scrollStrip,
    bool? virtualController,
    double? pointerSpeed,
    bool? diagnostics,
  }) => StreamSettings(
    width: width ?? this.width,
    height: height ?? this.height,
    fps: fps ?? this.fps,
    bitrate: bitrate ?? this.bitrate,
    playHostAudio: playHostAudio ?? this.playHostAudio,
    absoluteMouse: absoluteMouse ?? this.absoluteMouse,
    displayMode: displayMode ?? this.displayMode,
    videoDecoder: videoDecoder ?? this.videoDecoder,
    stretchVideo: stretchVideo ?? this.stretchVideo,
    mouseKeys: mouseKeys ?? this.mouseKeys,
    scrollStrip: scrollStrip ?? this.scrollStrip,
    virtualController: virtualController ?? this.virtualController,
    pointerSpeed: pointerSpeed ?? this.pointerSpeed,
    diagnostics: diagnostics ?? this.diagnostics,
  );

  Map<String, dynamic> toJson() => {
    'width': width,
    'height': height,
    'fps': fps,
    'bitrate': bitrate,
    'playHostAudio': playHostAudio,
    'absoluteMouse': absoluteMouse,
    'displayMode': displayMode.cliValue,
    'videoDecoder': videoDecoder.cliValue,
    'stretchVideo': stretchVideo,
    'mouseKeys': mouseKeys,
    'scrollStrip': scrollStrip,
    'virtualController': virtualController,
    'pointerSpeed': pointerSpeed,
    'diagnostics': diagnostics,
  };

  static StreamSettings fromJson(Object? json, {bool? defaultAbsoluteMouse}) {
    final fallbackMouse = defaultAbsoluteMouse ?? !Platform.isAndroid;
    if (json is! Map) {
      return StreamSettings(absoluteMouse: fallbackMouse);
    }
    final w = json['width'];
    final h = json['height'];
    final size = (w is int ? w : null, h is int ? h : null);
    final fps = json['fps'];
    final bitrate = json['bitrate'];
    final speed = json['pointerSpeed'];
    final displayMode = json['displayMode'];
    final videoDecoder = json['videoDecoder'];
    return StreamSettings(
      width: sizes.contains(size) ? size.$1! : 1920,
      height: sizes.contains(size) ? size.$2! : 1080,
      fps: fps is int && rates.contains(fps) ? fps : 60,
      bitrate: bitrate is int && bitrate >= 1000 && bitrate <= 150000
          ? bitrate
          : 8000,
      playHostAudio: json['playHostAudio'] == true,
      absoluteMouse: json['absoluteMouse'] is bool
          ? json['absoluteMouse'] as bool
          : fallbackMouse,
      displayMode: DesktopDisplayMode.fromString(
        displayMode is String ? displayMode : null,
      ),
      videoDecoder: DesktopVideoDecoder.fromString(
        videoDecoder is String ? videoDecoder : null,
      ),
      stretchVideo: json['stretchVideo'] == true,
      mouseKeys: json['mouseKeys'] != false,
      scrollStrip: json['scrollStrip'] != false,
      virtualController: json['virtualController'] == true,
      pointerSpeed: speed is num && speed >= 0.4 && speed <= 2.5
          ? speed.toDouble()
          : 1.0,
      diagnostics: json['diagnostics'] == true,
    );
  }

  static Future<StreamSettings> load() async {
    final v2 = await _store.getString(_key);
    if (v2 != null) {
      try {
        return fromJson(jsonDecode(v2));
      } on FormatException {
        // Fall through to defaults on corrupted store data.
      }
    }
    final values = await _store.getStringList(_legacyKey);
    if (values == null || values.length != 6) {
      return StreamSettings(absoluteMouse: !Platform.isAndroid);
    }
    final size = (int.tryParse(values[0]), int.tryParse(values[1]));
    final fps = int.tryParse(values[2]);
    final bitrate = int.tryParse(values[3]);
    return StreamSettings(
      width: sizes.contains(size) ? size.$1! : 1920,
      height: sizes.contains(size) ? size.$2! : 1080,
      fps: rates.contains(fps) ? fps! : 60,
      bitrate: bitrate != null && bitrate >= 1000 && bitrate <= 150000
          ? bitrate
          : 8000,
      playHostAudio: values[4] == 'true',
      absoluteMouse: values[5] == 'true',
    );
  }

  Future<void> save() => _store.setString(_key, jsonEncode(toJson()));
}
