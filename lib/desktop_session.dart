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

/// Pairs if required and returns when the native stream window disconnects.
/// [showPin] presents the PIN and may complete immediately. [hidePin] dismisses
/// that presentation on success, failure, timeout or cancellation.
/// [bitrate] is measured in kilobits per second.
Future<void> connectDesktop(
  String host,
  Future<void> Function(String pin) showPin, {
  void Function()? hidePin,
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
    // A software-only X11 display can advertise an unusable VDPAU device.
    final softwareOnly =
        videoDecoder == 'software' ||
        (videoDecoder == 'auto' &&
            Platform.isLinux &&
            Platform.environment['LIBGL_ALWAYS_SOFTWARE'] == '1');
    final targetApp = appName.trim().isEmpty ? 'Desktop' : appName.trim();
    await _run(helper, [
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
      if (softwareOnly) ...['--video-decoder', 'software'],
      if (videoDecoder == 'hardware') ...['--video-decoder', 'hardware'],
      '--',
      targetAddress,
      targetApp,
    ]);
  } finally {
    _pairing = null;
    _busy = false;
  }
}

Future<void> _run(
  File helper,
  List<String> arguments, {
  _Pairing? pairing,
  Future<void> Function(String)? onPin,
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
          } else if (line.startsWith('ERROR ')) {
            error ??= utf8.decode(base64.decode(line.substring(6)));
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
  } finally {
    if (pairing != null) pairing.process = null;
    await process.stdin.close();
    await process.exitCode;
  }
}
