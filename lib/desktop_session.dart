import 'dart:async';
import 'dart:convert';
import 'dart:io';

File _helper() {
  final root = File(Platform.resolvedExecutable).parent.uri;
  final String relative;
  if (Platform.isLinux) {
    relative = 'libexec/moonlight/usr/bin/moonlight';
  } else if (Platform.isWindows) {
    relative = 'libexec/moonlight/Moonlight.exe';
  } else if (Platform.isMacOS) {
    relative = '../Helpers/Moonlight.app/Contents/MacOS/Moonlight';
  } else {
    throw UnsupportedError('此平台不支持桌面串流');
  }
  return File.fromUri(root.resolve(relative));
}

class _Pairing {
  Process? process;
  String? stopped;

  void stop(String reason) {
    stopped ??= reason;
    // EOF wakes the helper's parent watcher, including while inside SDL.
    final child = process;
    if (child != null) unawaited(child.stdin.close());
  }
}

_Pairing? _pairing;
bool _busy = false;

/// Cancels discovery or an outstanding PIN request. Has no effect once streaming.
void cancelDesktopPairing() => _pairing?.stop('已取消配对');

class DesktopStreamConfig {
  const DesktopStreamConfig({
    required this.width,
    required this.height,
    required this.fps,
    required this.bitrate,
    required this.playHostAudio,
    required this.absoluteMouse,
    this.viewOnly = false,
    this.displayMode = 'windowed',
    this.videoDecoder = 'auto',
    this.diagnostics = false,
  });

  final int width;
  final int height;
  final int fps;
  final int bitrate;
  final bool playHostAudio;
  final bool absoluteMouse;
  final bool viewOnly;
  final String displayMode;
  final String videoDecoder;
  final bool diagnostics;

  static const _validDisplayModes = {'windowed', 'borderless', 'fullscreen'};
  static const _validDecoders = {'auto', 'hardware', 'software'};

  DesktopStreamConfig mergeReconnect(Map<String, dynamic> json) {
    final w = json['width'];
    final h = json['height'];
    final nextWidth = w is int && w >= 640 && w <= 7680 ? w : width;
    final nextHeight = h is int && h >= 360 && h <= 4320 ? h : height;
    final nextFps = json['fps'] is int &&
            (json['fps'] as int) >= 15 &&
            (json['fps'] as int) <= 240
        ? json['fps'] as int
        : fps;
    final nextBitrate = json['bitrate'] is int &&
            (json['bitrate'] as int) >= 1000 &&
            (json['bitrate'] as int) <= 150000
        ? json['bitrate'] as int
        : bitrate;
    final rawMode = json['displayMode'];
    final nextDisplayMode =
        rawMode is String && _validDisplayModes.contains(rawMode)
        ? rawMode
        : displayMode;
    final rawDecoder = json['videoDecoder'];
    final nextDecoder =
        rawDecoder is String && _validDecoders.contains(rawDecoder)
        ? rawDecoder
        : videoDecoder;
    return DesktopStreamConfig(
      width: nextWidth,
      height: nextHeight,
      fps: nextFps,
      bitrate: nextBitrate,
      playHostAudio: json['playHostAudio'] is bool
          ? json['playHostAudio'] as bool
          : playHostAudio,
      absoluteMouse: json['absoluteMouse'] is bool
          ? json['absoluteMouse'] as bool
          : absoluteMouse,
      viewOnly: json['viewOnly'] is bool ? json['viewOnly'] as bool : viewOnly,
      displayMode: nextDisplayMode,
      videoDecoder: nextDecoder,
      diagnostics: json['diagnostics'] is bool
          ? json['diagnostics'] as bool
          : diagnostics,
    );
  }

  List<String> toStreamArguments(
    String targetAddress,
    String targetApp, {
    bool? softwareOnlyOverride,
  }) {
    // A software-only X11 display can advertise an unusable VDPAU device.
    final softwareOnly =
        softwareOnlyOverride ??
        (videoDecoder == 'software' ||
            (videoDecoder == 'auto' &&
                Platform.isLinux &&
                Platform.environment['LIBGL_ALWAYS_SOFTWARE'] == '1'));
    return [
      'stream',
      '--no-quit-after',
      '--display-mode',
      displayMode,
      if (viewOnly) '--view-only',
      '--resolution',
      '${width}x$height',
      '--fps',
      '$fps',
      '--bitrate',
      '$bitrate',
      playHostAudio ? '--audio-on-host' : '--no-audio-on-host',
      absoluteMouse ? '--absolute-mouse' : '--no-absolute-mouse',
      diagnostics ? '--performance-overlay' : '--no-performance-overlay',
      if (softwareOnly) ...['--video-decoder', 'software'],
      if (videoDecoder == 'hardware') ...['--video-decoder', 'hardware'],
      '--',
      targetAddress,
      targetApp,
    ];
  }
}

/// Pairs if required and returns when the native stream window disconnects.
/// [showPin] presents the PIN and may complete immediately. [hidePin] dismisses
/// that presentation on success, failure, timeout or cancellation.
/// [bitrate] is measured in kilobits per second.
Future<void> connectDesktop(
  String host,
  Future<void> Function(String pin) showPin, {
  void Function()? hidePin,
  required void Function(bool) onStreamingChanged,
  int port = 47989,
  required int width,
  required int height,
  required int fps,
  required int bitrate,
  required bool playHostAudio,
  required bool absoluteMouse,
  bool viewOnly = false,
  String appName = 'Desktop',
  String displayMode = 'windowed',
  String videoDecoder = 'auto',
  bool diagnostics = false,
}) async {
  if (_busy) throw StateError('已有连接正在进行中');
  final address = host.trim();
  if (address.isEmpty) throw ArgumentError('请输入主机地址');
  final targetAddress = port == 47989
      ? address
      : (address.contains(':') ? '[$address]:$port' : '$address:$port');
  final helper = _helper();
  _busy = true;
  final pairing = _Pairing();
  _pairing = pairing;
  var pinShown = false;
  try {
    if (!await helper.exists()) throw StateError('安装包缺少桌面串流组件，请重新安装');
    final deadline = Timer(
      const Duration(minutes: 2),
      () => pairing.stop('配对超时，请重试'),
    );
    try {
      await _run(
        helper,
        ['pair', '--', targetAddress],
        pairing: pairing,
        onPin: (pin) {
          pinShown = true;
          return showPin(pin);
        },
      );
    } finally {
      deadline.cancel();
      _pairing = null;
      if (pinShown) hidePin?.call();
    }
    final targetApp = appName.trim().isEmpty ? 'Desktop' : appName.trim();
    var config = DesktopStreamConfig(
      width: width,
      height: height,
      fps: fps,
      bitrate: bitrate,
      playHostAudio: playHostAudio,
      absoluteMouse: absoluteMouse,
      viewOnly: viewOnly,
      displayMode: displayMode,
      videoDecoder: videoDecoder,
      diagnostics: diagnostics,
    );
    while (true) {
      final reconnect = await _run(
        helper,
        config.toStreamArguments(targetAddress, targetApp),
        onStreamingChanged: onStreamingChanged,
      );
      if (reconnect == null) break;
      config = config.mergeReconnect(reconnect);
    }
  } finally {
    _pairing = null;
    _busy = false;
  }
}

Future<Map<String, dynamic>?> _run(
  File helper,
  List<String> arguments, {
  _Pairing? pairing,
  Future<void> Function(String)? onPin,
  void Function(bool)? onStreamingChanged,
}) async {
  final process = await Process.start(
    helper.path,
    arguments,
    workingDirectory: helper.parent.path,
    environment: {'SM_REMOTE_PARENT_PIPE': '1'},
  );
  if (pairing != null) {
    pairing.process = process;
    if (pairing.stopped != null) pairing.stop(pairing.stopped!);
  }
  String? error;
  Map<String, dynamic>? reconnect;
  var ok = false;
  var tail = '';
  try {
    // Always drain both pipes concurrently, including throughout a long stream.
    // Only expose bounded startup diagnostics if no structured error arrived.
    final stderrDone = process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .forEach((chunk) {
          tail += chunk;
          if (tail.length > 2048) tail = tail.substring(tail.length - 2048);
        });
    // A dialog callback may return only after hidePin dismisses it. Continue
    // reading the helper while the dialog is open; only its errors interrupt us.
    final presentationFailure = Completer<void>();
    final stdoutDone = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .forEach((line) {
          if (line == 'OK') {
            ok = true;
          } else if (line == 'CONNECTED') {
            onStreamingChanged?.call(true);
          } else if (line.startsWith('ERROR ')) {
            error ??= utf8.decode(base64.decode(line.substring(6)));
          } else if (line.startsWith('RECONNECT ')) {
            final decoded = jsonDecode(
              utf8.decode(base64.decode(line.substring(10))),
            );
            if (decoded is Map<String, dynamic>) {
              reconnect = decoded;
              onStreamingChanged?.call(false);
            }
          } else if (line.startsWith('PIN ') &&
              onPin != null &&
              pairing?.stopped == null) {
            final pin = line.substring(4);
            if (!RegExp(r'^[0-9]{4}$').hasMatch(pin)) {
              throw const FormatException('配对码格式错误');
            }
            Future<void>.sync(() => onPin(pin)).then<void>(
              (_) {},
              onError: (Object error, StackTrace trace) {
                if (!presentationFailure.isCompleted) {
                  presentationFailure.completeError(error, trace);
                }
              },
            );
          }
        });
    await Future.any<void>([
      Future.wait([stderrDone, stdoutDone], eagerError: true),
      presentationFailure.future,
    ]);
    final code = await process.exitCode;
    final stopped = pairing?.stopped;
    if (stopped != null) throw StateError(stopped);
    if (error != null) throw StateError(error!);
    if (!ok || code != 0) {
      throw StateError('桌面串流组件异常退出 ($code)\n${tail.trim()}');
    }
    return reconnect;
  } finally {
    if (pairing != null) pairing.process = null;
    await process.stdin.close();
    await process.exitCode;
  }
}
