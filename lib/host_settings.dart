import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

class HostAppEntry {
  const HostAppEntry({required this.name, required this.cmd});

  final String name;
  final String cmd;

  Map<String, String> toJson() => {'name': name, 'cmd': cmd};

  static HostAppEntry? fromJson(Object? json) {
    if (json case {'name': String name, 'cmd': String cmd}) {
      final cleanName = name.trim();
      final cleanCmd = cmd.trim();
      if (cleanName.isNotEmpty &&
          cleanName.toLowerCase() != 'desktop' &&
          cleanCmd.isNotEmpty &&
          HostSettings.validateText(cleanName) == null &&
          !RegExp(r'[\x00-\x1f\x7f]').hasMatch(cleanCmd)) {
        return HostAppEntry(name: cleanName, cmd: cleanCmd);
      }
    }
    return null;
  }

  static List<HostAppEntry> platformSuggestions() {
    if (Platform.isWindows) {
      return const [
        HostAppEntry(name: 'Terminal', cmd: 'wt.exe'),
        HostAppEntry(name: 'Command Prompt', cmd: 'cmd.exe'),
        HostAppEntry(name: 'Explorer', cmd: 'explorer.exe'),
        HostAppEntry(name: 'Task Manager', cmd: 'taskmgr.exe'),
      ];
    }
    if (Platform.isMacOS) {
      return const [
        HostAppEntry(name: 'Terminal', cmd: 'open -a Terminal'),
        HostAppEntry(name: 'Finder', cmd: 'open -a Finder'),
        HostAppEntry(name: 'Safari', cmd: 'open -a Safari'),
      ];
    }
    return const [
      HostAppEntry(name: 'Terminal', cmd: 'x-terminal-emulator'),
      HostAppEntry(name: 'Files', cmd: 'xdg-open ~'),
      HostAppEntry(name: 'Browser', cmd: 'xdg-open https://about:blank'),
    ];
  }
}

class HostSettings {
  const HostSettings({
    this.name = '',
    this.port = defaultPort,
    this.capture = '',
    this.outputName = '',
    this.encoder = '',
    this.maxBitrate = 0,
    this.hevc = true,
    this.av1 = true,
    this.streamAudio = true,
    this.audioSink = '',
    this.keyboard = true,
    this.mouse = true,
    this.controller = true,
    this.requireEncryption = true,
    this.privacyScreen = false,
    this.clipboardSync = false,
    this.autoStartHost = false,
    this.quickApps = const [],
  });

  static final defaultName = Platform.localHostname.replaceAll(
    RegExp(r'[^a-zA-Z0-9_.-]'),
    '-',
  );

  String get displayName => name.isEmpty ? defaultName : name;

  static const defaultPort = 47989;
  static const minPort = 1030;
  static const maxPort = 65500;

  final String name, capture, outputName, encoder, audioSink;
  final int port, maxBitrate;
  final bool hevc,
      av1,
      streamAudio,
      keyboard,
      mouse,
      controller,
      requireEncryption,
      privacyScreen,
      clipboardSync,
      autoStartHost;
  final List<HostAppEntry> quickApps;

  static final _preferences = SharedPreferencesAsync();
  static const _key = 'sm_remote.host.settings.v1';
  static const bitrateLimits = [0, 5000, 10000, 20000, 40000, 60000, 100000];

  static Map<String, String> get captureOptions => {
    '': '自动',
    if (Platform.isLinux) ...{
      'portal': '桌面门户（PipeWire）',
      'kwin': 'KDE Wayland（KWin）',
      'wlr': 'wlroots Wayland',
      'x11': 'X11',
      'kms': 'KMS（DRM 直接捕获，需 CAP_SYS_ADMIN）',
      'nvfbc': 'NVIDIA NvFBC（X11）',
    },
    if (Platform.isWindows) ...{'ddx': 'DirectX 桌面复制', 'wgc': 'Windows 图形捕获'},
  };

  static Map<String, String> get encoderOptions => {
    '': '自动',
    if (Platform.isLinux || Platform.isWindows) 'nvenc': 'NVIDIA NVENC',
    if (Platform.isLinux) ...{'vaapi': 'VA-API', 'vulkan': 'Vulkan Video'},
    if (Platform.isWindows) ...{
      'quicksync': 'Intel Quick Sync',
      'amdvce': 'AMD AMF',
      'mediafoundation': 'Media Foundation',
    },
    if (Platform.isMacOS) 'videotoolbox': 'Apple VideoToolbox',
    'software': '软件编码（CPU）',
  };

  static String? validateText(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    // Sunshine parses # as a comment and [ as the start of a list value.
    if (RegExp(r'[\x00-\x1f\x7f#]').hasMatch(trimmed) ||
        trimmed.startsWith('[')) {
      return '不能包含控制字符、#，或以 [ 开头';
    }
    if (utf8.encode(trimmed).length > 255) return '内容过长';
    return null;
  }

  static String? validatePort(String? value) {
    final number = int.tryParse(value?.trim() ?? '');
    if (number == null || number < minPort || number > maxPort) {
      return '请输入 $minPort–$maxPort 之间的端口号';
    }
    return null;
  }

  HostSettings copyWith({
    String? name,
    int? port,
    String? capture,
    String? outputName,
    String? encoder,
    int? maxBitrate,
    bool? hevc,
    bool? av1,
    bool? streamAudio,
    String? audioSink,
    bool? keyboard,
    bool? mouse,
    bool? controller,
    bool? requireEncryption,
    bool? privacyScreen,
    bool? clipboardSync,
    bool? autoStartHost,
    List<HostAppEntry>? quickApps,
  }) => HostSettings(
    name: name ?? this.name,
    port: port ?? this.port,
    capture: capture ?? this.capture,
    outputName: outputName ?? this.outputName,
    encoder: encoder ?? this.encoder,
    maxBitrate: maxBitrate ?? this.maxBitrate,
    hevc: hevc ?? this.hevc,
    av1: av1 ?? this.av1,
    streamAudio: streamAudio ?? this.streamAudio,
    audioSink: audioSink ?? this.audioSink,
    keyboard: keyboard ?? this.keyboard,
    mouse: mouse ?? this.mouse,
    controller: controller ?? this.controller,
    requireEncryption: requireEncryption ?? this.requireEncryption,
    privacyScreen: privacyScreen ?? this.privacyScreen,
    clipboardSync: clipboardSync ?? this.clipboardSync,
    autoStartHost: autoStartHost ?? this.autoStartHost,
    quickApps: quickApps ?? this.quickApps,
  );

  static Future<HostSettings> load() async {
    final saved = await _preferences.getString(_key);
    if (saved == null) {
      return HostSettings(
        streamAudio: await _preferences.getBool('sm_remote.host.audio') ?? true,
        requireEncryption:
            await _preferences.getBool('sm_remote.host.encryption') ?? true,
      );
    }
    try {
      final values = jsonDecode(saved);
      if (values is! Map<String, dynamic>) {
        return const HostSettings();
      }
      return HostSettings.fromJson(values);
    } on FormatException {
      return const HostSettings();
    }
  }

  factory HostSettings.fromJson(Map<String, dynamic> values) {
    String text(String key) {
      final value = values[key];
      return value is String && validateText(value) == null ? value.trim() : '';
    }

    bool enabled(String key) => values[key] != false;
    final capture = text('capture');
    final encoder = text('encoder');
    final limit = values['maxBitrate'];
    final rawPort = values['port'];
    final rawApps = values['quickApps'];
    final apps = <HostAppEntry>[
      if (rawApps is List)
        for (final item in rawApps)
          if (HostAppEntry.fromJson(item) case final HostAppEntry app) app,
    ];
    return HostSettings(
      name: text('name'),
      port: rawPort is int && rawPort >= minPort && rawPort <= maxPort
          ? rawPort
          : defaultPort,
      capture: captureOptions.containsKey(capture) ? capture : '',
      outputName: text('outputName'),
      encoder: encoderOptions.containsKey(encoder) ? encoder : '',
      maxBitrate: limit is int && bitrateLimits.contains(limit) ? limit : 0,
      hevc: enabled('hevc'),
      av1: enabled('av1'),
      streamAudio: enabled('streamAudio'),
      audioSink: text('audioSink'),
      keyboard: enabled('keyboard'),
      mouse: enabled('mouse'),
      controller: enabled('controller'),
      requireEncryption: enabled('requireEncryption'),
      privacyScreen: values['privacyScreen'] == true,
      clipboardSync: values['clipboardSync'] == true,
      autoStartHost: values['autoStartHost'] == true,
      quickApps: apps,
    );
  }

  Future<void> save() => _preferences.setString(
    _key,
    jsonEncode({
      'name': name,
      'port': port,
      'capture': capture,
      'outputName': outputName,
      'encoder': encoder,
      'maxBitrate': maxBitrate,
      'hevc': hevc,
      'av1': av1,
      'streamAudio': streamAudio,
      'audioSink': audioSink,
      'keyboard': keyboard,
      'mouse': mouse,
      'controller': controller,
      'requireEncryption': requireEncryption,
      if (privacyScreen) 'privacyScreen': true,
      if (clipboardSync) 'clipboardSync': true,
      if (autoStartHost) 'autoStartHost': true,
      if (quickApps.isNotEmpty)
        'quickApps': quickApps.map((app) => app.toJson()).toList(),
    }),
  );

  String appsJson() => jsonEncode({
    'env': <String, String>{},
    'apps': [
      {'name': 'Desktop', 'image-path': 'desktop.png'},
      for (final app in quickApps)
        {
          'name': app.name,
          'detached': [app.cmd],
          'image-path': 'desktop.png',
        },
    ],
  });

  String sunshineOptions() {
    String flag(bool value) => value ? 'enabled' : 'disabled';
    final entries = {
      'sunshine_name': displayName,
      if (capture.isNotEmpty) 'capture': capture,
      if (outputName.isNotEmpty) 'output_name': outputName,
      if (encoder.isNotEmpty) 'encoder': encoder,
      'max_bitrate': '$maxBitrate',
      'hevc_mode': hevc ? '0' : '1',
      'av1_mode': av1 ? '0' : '1',
      'stream_audio': flag(streamAudio),
      if (streamAudio && audioSink.isNotEmpty) 'audio_sink': audioSink,
      'keyboard': flag(keyboard),
      'mouse': flag(mouse),
      if (!mouse) 'native_pen_touch': 'disabled',
      'controller': flag(controller),
      'lan_encryption_mode': requireEncryption ? '2' : '0',
      'wan_encryption_mode': requireEncryption ? '2' : '1',
    };
    return entries.entries
        .map((entry) => '${entry.key} = ${entry.value}')
        .join('\n');
  }
}
