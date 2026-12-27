import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'host_recovery.dart';
import 'host_settings.dart';
import 'linux_kms.dart';
import 'session_tools.dart';

class HostPeer {
  const HostPeer({required this.id, required this.name, this.address});

  final String id;
  final String name;
  final String? address;

  static String? validateName(String name) {
    final label = name.trim();
    if (label.isEmpty) return '请输入设备名称';
    if (utf8.encode(label).length > 128) return '设备名称不能超过 128 字节';
    return null;
  }
}

/// Opt-in Sunshine host. The packaged launcher keeps Sunshine tied to the
/// lifetime of this app, including when normal Flutter exit hooks do not run.
class HostRuntime extends ChangeNotifier {
  static List<int> _tcpPortsFor(int basePort) => [
    basePort - 5,
    basePort,
    basePort + 1,
    basePort + 21,
  ];
  static List<int> _udpPortsFor(int basePort) => [
    basePort + 9,
    basePort + 10,
    basePort + 11,
  ];
  static HostRuntime? _owner;

  static const screenRecordingDenied = 'macOS 未允许当前版本录制屏幕。请在「本机被控」中查看授权步骤。';

  // Sunshine checks CGPreflightScreenCaptureAccess in the actual capture
  // process on each start. A separate permission cache can outlive its grant.
  @visibleForTesting
  static String? captureFailure(String output, {bool kms = false}) {
    if (kms && output.contains('KMS requires Linux pidfd support')) {
      return '当前系统不支持安全管理 KMS 进程，请检查 Linux 内核版本和沙箱限制。';
    }
    if (kms && output.contains('Unable to initialize capture method')) {
      return 'KMS 无法读取显示器。请检查显卡驱动、当前桌面的 DRM 设备访问权限，或将捕获方式改为自动。';
    }
    if (output.contains('No screen capture permission!')) {
      return screenRecordingDenied;
    }
    if (output.contains('Video failed to find working encoder')) {
      return 'Sunshine 无法捕获屏幕或找到可用的编码器。请检查显示器、录屏权限和图形驱动。';
    }
    return null;
  }

  final _recovery = HostRecovery();
  _HostProcess? _host;
  Future<void>? _starting;
  Future<void>? _stopping;
  RandomAccessFile? _lock;
  HostSettings _activeSettings = const HostSettings();
  bool _ready = false;
  bool _disposed = false;
  bool _wanted = false;
  String? _lastError;
  String? _lastExit;

  bool get running => _ready;
  int? get recoveryAttempt => _recovery.attempt;
  int get recoveryLimit => _recovery.limit;
  int get port => _activeSettings.port;
  String get displayName => _activeSettings.displayName;
  bool get privacyActive => _host?.tools?.privacyActive ?? false;
  bool get clipboardActive => _host?.tools?.clipboardActive ?? false;
  String? get lastError => _lastError;

  Future<void> start() async {
    if (_disposed) throw StateError('主机控制器已关闭');
    final stopping = _stopping;
    if (stopping != null) await stopping;
    if (_disposed) throw StateError('主机控制器已关闭');
    if (_ready || recoveryAttempt != null) return;
    final starting = _starting;
    if (starting != null) return starting;
    _wanted = true;
    _lastError = null;
    return _trackStart(_start());
  }

  Future<void> _trackStart(Future<void> task) async {
    _starting = task;
    try {
      await task;
    } finally {
      if (identical(_starting, task)) _starting = null;
    }
  }

  Future<void> _start() async {
    try {
      final bundle = _HostBundle.locate();
      if (!await bundle.launcher.exists() || !await bundle.executable.exists()) {
        throw StateError('应用中缺少 Sunshine 主机组件');
      }
      final settings = await HostSettings.load();
      final basePort = settings.port;
      _activeSettings = settings;
      await _checkPorts(basePort);
      _checkWanted();
      if (_owner != null) throw StateError('另一个窗口正在管理主机');
      _owner = this;
      final data = await _privateData();
      _lock = await _file(data, 'host.lock').open(mode: FileMode.append);
      try {
        await _lock!.lock(FileLock.exclusive);
      } on FileSystemException {
        throw StateError('另一个 SM 远程实例正在管理主机');
      }
      await _launch(bundle, data);
    } catch (error) {
      await _release();
      if (_wanted) {
        _wanted = false;
        _lastError = _startError(error);
        _notify();
      }
      rethrow;
    }
  }

  static String _startError(Object error) =>
      error is StateError ? error.message : '无法启动 Sunshine：$error';

  // Keep the instance lock and the settings that were active when hosting
  // started. Pending settings only take effect on an explicit stop/start.
  Future<void> _launch(_HostBundle bundle, Directory data) async {
    final settings = _activeSettings;
    final basePort = settings.port;
    try {
      _checkWanted();
      await _checkPorts(basePort);
      _checkWanted();
      final launch = await bundle.prepare(data, settings.capture);
      final password = _randomSecret(32);
      final salt = _randomSecret(16);
      const username = 'sm-remote';
      // Sunshine's util::hex(crypto::hash(...)) writes reversed digest bytes
      // in uppercase. Keep the plaintext credential in Dart memory only.
      final digest = sha256.convert(utf8.encode('$password$salt')).bytes;
      final hash = digest.reversed.map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase();
      await _file(launch.state, 'api.json').writeAsString(jsonEncode({
        'username': username,
        'salt': salt,
        'password': hash,
      }), flush: true);
      await _file(launch.state, 'apps.json').writeAsString(
        settings.appsJson(),
        flush: true,
      );
      final config = _file(launch.state, 'sunshine.conf');
      await config.writeAsString('''
port = $basePort
address_family = ipv4
origin_web_ui_allowed = pc
upnp = disabled
system_tray = disabled
min_log_level = info
file_apps = apps.json
file_state = pairings.json
credentials_file = api.json
cert = server.crt
pkey = server.key
log_path = sunshine.log
${settings.sunshineOptions()}
install_steam_audio_drivers = disabled
''', flush: true);
      _checkWanted();
      final process = await Process.start(
        bundle.launcher.path,
        [if (launch.privilegedHost) '--kms', launch.executable.path],
        workingDirectory: launch.workingDirectory.path,
        environment: launch.environment,
        includeParentEnvironment: false,
      );
      final host = _HostProcess(
        process,
        'Basic ${base64.encode(utf8.encode('$username:$password'))}',
        basePort,
        kms: settings.capture == 'kms',
      );
      _host = host;
      final stopwatch = Stopwatch()..start();
      final certificate = _file(launch.state, 'server.crt');
      while (stopwatch.elapsed < const Duration(seconds: 30)) {
        _checkWanted();
        final exitCode = host.exitCode;
        if (exitCode != null) throw StateError(host.exitMessage(exitCode));
        host.checkCapture();
        if (host.api == null && await certificate.exists()) {
          try {
            final pem = await certificate.readAsString();
            final match = RegExp(r'-----BEGIN CERTIFICATE-----\s*([\s\S]+?)\s*-----END CERTIFICATE-----').firstMatch(pem);
            if (match != null) {
              host.pinCertificate(base64.decode(match[1]!.replaceAll(RegExp(r'\s+'), '')));
            }
          } on FileSystemException {
            // Sunshine may still be writing server.crt (e.g., Windows file lock).
          } on FormatException {
            // Retry on the next tick once the PEM write completes.
          }
        }
        if (host.api != null) {
          try {
            final status = await host.request('GET', '/api/clients/list');
            _peers(status, 'named_certs', 'uuid');
            for (final port in [basePort, basePort - 5, basePort + 21]) {
              final socket = await Socket.connect(
                InternetAddress.loopbackIPv4,
                port,
                timeout: const Duration(milliseconds: 400),
              );
              socket.destroy();
            }
            _checkWanted();
            host.checkCapture();
            if (host.exitCode == null) {
              if (settings.privacyScreen || settings.clipboardSync) {
                final tools = await SessionTools.start(
                  settings,
                  launch.state,
                  _file(bundle.root, Platform.isWindows ? 'sm-privacy.exe' : 'sm-privacy'),
                  _notify,
                );
                host.attachTools(tools);
                _checkWanted();
                if (host.exitCode != null) throw StateError(host.exitMessage(host.exitCode!));
              }
              _ready = true;
              _lastError = null;
              _recovery.ready();
              // An unrequested exit can also have status zero. Register only
              // after the API, streaming ports and session tools are ready.
              unawaited(host.exited.then((code) {
                if (!identical(_host, host) || !_ready || !_wanted) return;
                _ready = false;
                final reason = host.exitMessage(code);
                // Sunshine rotates its log when the replacement starts.
                _lastExit = '[${DateTime.now()}] 最近一次意外退出：$reason';
                unawaited(_trackStart(_recover(bundle, data, reason)));
              }));
              _notify();
              return;
            }
          } on SocketException {
            // The GameStream, RTSP and configuration servers start separately.
          } on HandshakeException {
            // Do not send credentials until our private certificate is served.
          } on TimeoutException {
            // The configuration server may still be starting.
          } on HttpException {
            // The connection may close before startup finishes.
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      throw StateError('Sunshine 主机启动超时${host.diagnostic}');
    } catch (_) {
      await _closeHost();
      rethrow;
    }
  }

  Future<void> _recover(_HostBundle bundle, Directory data, String reason) async {
    while (_wanted && reason != screenRecordingDenied) {
      final retry = _recovery.schedule();
      if (retry == null) break;
      _notify();
      // Start the delay while old API and privacy/clipboard sessions close.
      // Never start another instance if cleanup itself failed.
      if (_host != null) {
        try {
          await _closeHost();
        } catch (error) {
          if (!_wanted) return;
          _lastError = '无法关闭上一次被控会话，已停止自动恢复。\n$error';
          unawaited(stop());
          return;
        }
      }
      if (!await retry || !_wanted) return;
      try {
        await _launch(bundle, data);
        return;
      } catch (error) {
        reason = _startError(error);
      }
    }
    if (!_wanted) return;
    _lastError = reason == screenRecordingDenied
        ? reason
        : 'Sunshine 已尝试重启 $recoveryLimit 次，仍未稳定运行。请检查运行日志后重新开启被控。\n$reason';
    // stop() waits for this task before releasing the instance lock.
    unawaited(stop());
  }

  void _checkWanted() {
    if (!_wanted) throw StateError('已取消启动主机');
  }

  Future<void> stop() async {
    final stopping = _stopping;
    if (stopping != null) return stopping;
    _wanted = false;
    _recovery.cancel();
    final task = Future<void>.microtask(_stop);
    _stopping = task;
    try {
      await task;
    } finally {
      _stopping = null;
    }
  }

  Future<void> _stop() async {
    _ready = false;
    _notify();
    final starting = _starting;
    if (starting != null) {
      _host?.requestStop();
      try {
        await starting;
      } catch (_) {
        // start() owns the error and cleans up partial starts.
      }
    }
    await _release();
  }

  Future<void> _closeHost() async {
    final host = _host;
    _host = null;
    if (host != null) await host.shutdown();
  }

  Future<void> _release() async {
    try {
      await _closeHost();
    } finally {
      final lock = _lock;
      _lock = null;
      try {
        if (lock != null) await lock.close();
      } finally {
        if (identical(_owner, this)) _owner = null;
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  static Future<void> _checkPorts(int basePort) async {
    for (final port in _tcpPortsFor(basePort)) {
      final ServerSocket socket;
      try {
        socket = await ServerSocket.bind(InternetAddress.anyIPv4, port);
      } on SocketException {
        // Also classify occupied ports on platforms that use different errno values.
        throw StateError('无法监听 TCP $port。端口可能已被另一个 Sunshine 实例或其他应用占用。');
      }
      await socket.close();
    }
    for (final port in _udpPortsFor(basePort)) {
      try {
        final socket = await RawDatagramSocket.bind(
          InternetAddress.anyIPv4,
          port,
          reuseAddress: false,
          reusePort: false,
        );
        socket.close();
      } on SocketException {
        throw StateError('无法监听 UDP $port。端口可能已被另一个 Sunshine 实例或其他应用占用。');
      }
    }
  }

  _HostProcess get _runningHost {
    final host = _host;
    if (!_ready || host == null) throw StateError('主机未运行');
    return host;
  }

  @visibleForTesting
  static ({List<HostPeer> active, List<HostPeer> stale})
  deduplicatePendingPairings(List<HostPeer> peers) {
    // Sunshine returns pending pairings oldest-to-newest. If a client exited
    // mid-pairing and re-initiated pairing, keep the newest request per
    // (address, name) and mark older duplicates stale.
    final active = <HostPeer>[];
    final stale = <HostPeer>[];
    final seen = <(String, String)>{};
    for (final peer in peers.reversed) {
      final address = peer.address?.trim() ?? '';
      final name = peer.name.trim();
      if (address.isNotEmpty && name.isNotEmpty) {
        final key = (address, name);
        if (!seen.add(key)) {
          stale.add(peer);
          continue;
        }
      }
      active.add(peer);
    }
    return (active: active, stale: stale);
  }

  Future<List<HostPeer>> pending() async {
    final result = await _runningHost.request('GET', '/api/pin');
    final peers = _peers(result, 'pairings', 'id');
    final split = deduplicatePendingPairings(peers);
    for (final stale in split.stale) {
      unawaited(cancelPairing(stale.id).catchError((_) => false));
    }
    return split.active;
  }

  Future<bool> cancelPairing(String id) async {
    if (!RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(id)) {
      throw ArgumentError('无效的配对请求 ID');
    }
    final result = await _runningHost.request(
      'DELETE',
      '/api/pin',
      payload: {'pairing_id': id},
    );
    return result['status'] == true;
  }

  Future<void> approve(String id, String pin, String name) async {
    if (!RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(id)) {
      throw ArgumentError('无效的配对请求 ID');
    }
    if (!RegExp(r'^[0-9]{4}$').hasMatch(pin)) throw ArgumentError('PIN 必须为四位数字');
    final error = HostPeer.validateName(name);
    if (error != null) throw ArgumentError(error);
    final result = await _runningHost.request('POST', '/api/pin', payload: {
      'pairing_id': id,
      'pin': pin,
      'name': name.trim(),
    }, timeout: const Duration(seconds: 14));
    if (result['status'] != true) {
      throw StateError('配对未完成。请核对 PIN，并确认客户端仍在等待配对。');
    }
  }

  Future<List<HostPeer>> clients() async {
    final result = await _runningHost.request('GET', '/api/clients/list');
    return _peers(result, 'named_certs', 'uuid');
  }

  Future<void> revoke(String id) async {
    final host = _runningHost;
    // Disabling a client terminates its active sessions in this release.
    // The unpair endpoint alone only removes its credentials.
    final disabled = await host.request('POST', '/api/clients/update', payload: {
      'uuid': id,
      'enabled': false,
    });
    if (disabled['status'] != true) throw StateError('该设备已取消配对或不存在');
    host.tools?.disconnect();
    final result = await host.request('POST', '/api/clients/unpair', payload: {'uuid': id});
    if (result['status'] != true) throw StateError('该设备已取消配对或不存在');
  }

  @visibleForTesting
  static Future<String> readTailText(File file, {int maxChars = 12000}) async {
    final handle = await file.open(mode: FileMode.read);
    try {
      final length = await handle.length();
      final maxBytes = maxChars * 4;
      final start = length > maxBytes ? length - maxBytes : 0;
      if (start > 0) await handle.setPosition(start);
      final bytes = await handle.read(length - start);
      final content = utf8.decode(bytes, allowMalformed: true);
      if (content.length <= maxChars) return content;
      return content.substring(content.length - maxChars);
    } finally {
      await handle.close();
    }
  }

  Future<String> readRecentLog({int maxChars = 12000}) async {
    try {
      final data = await _privateData();
      final bundle = _HostBundle.locate();
      final launch = bundle.stateDirectory(data);
      final log = _file(launch, 'sunshine.log');
      final exit = _lastExit;
      if (exit != null && exit.length + 2 >= maxChars) {
        return exit.substring(0, min(maxChars, exit.length));
      }
      if (!await log.exists()) return exit ?? '暂无运行日志';
      if (exit == null) return await readTailText(log, maxChars: maxChars);
      final tail = await readTailText(log, maxChars: maxChars - exit.length - 2);
      return '$tail\n\n$exit';
    } on Exception catch (error) {
      return '无法读取运行日志：$error';
    }
  }

  static List<HostPeer> _peers(Map<String, dynamic> result, String key, String idKey) {
    final rows = result[key];
    if (rows is! List) throw const FormatException('Sunshine 返回了无效的设备列表');
    return [for (final row in rows) HostPeer(
      id: row[idKey] as String,
      name: row['name'] as String,
      address: row['address'] as String?,
    )];
  }
}

File _file(Directory dir, String name) => File.fromUri(dir.uri.resolve(name));
Directory _directory(Directory dir, String name) => Directory.fromUri(dir.uri.resolve('$name/'));

String _randomSecret(int bytes) {
  final random = Random.secure();
  return base64Url.encode(List.generate(bytes, (_) => random.nextInt(256)));
}

Future<Directory> _privateData() async {
  final env = Platform.environment;
  final String? base;
  if (Platform.isWindows) {
    base = env['LOCALAPPDATA'];
  } else if (Platform.isMacOS) {
    final home = env['HOME'];
    base = home == null ? null : '$home/Library/Application Support';
  } else {
    final xdg = env['XDG_STATE_HOME'];
    final home = env['HOME'];
    base = xdg != null && xdg.startsWith('/') ? xdg : home == null ? null : '$home/.local/state';
  }
  if (base == null || base.isEmpty) throw StateError('无法定位应用的主机数据目录');
  final data = _directory(Directory(base), 'sm-remote-host');
  await data.create(recursive: true);
  if (!Platform.isWindows) {
    final result = await Process.run('/bin/chmod', ['700', data.path]);
    if (result.exitCode != 0) throw StateError('无法保护主机数据目录');
  }
  return data;
}

class _HostBundle {
  const _HostBundle(this.root, this.launcher, this.executable);

  final Directory root;
  final File launcher;
  final File executable;

  factory _HostBundle.locate() {
    final parent = File(Platform.resolvedExecutable).parent;
    if (Platform.isLinux || Platform.isWindows) {
      final root = Platform.isLinux ? LinuxKms.bundle : _directory(parent, 'libexec/sunshine');
      return Platform.isLinux
          ? _HostBundle(root, _file(root, 'sm-host-supervisor'), _file(root, 'usr/bin/sunshine'))
          : _HostBundle(root, _file(root, 'sm-host-supervisor.exe'), _file(root, 'sunshine.exe'));
    }
    if (Platform.isMacOS) {
      final helpers = _directory(parent, '../Helpers');
      return _HostBundle(helpers, _file(helpers, 'sm-host-supervisor'),
          _file(helpers, 'Sunshine-arm64.app/Contents/MacOS/Sunshine'));
    }
    throw UnsupportedError('此平台不支持远程主机');
  }

  Directory stateDirectory(Directory data) {
    if (Platform.isLinux) return _directory(data, 'sunshine');
    if (Platform.isMacOS) return _directory(data, '.config/sunshine');
    return _directory(data, 'portable/config');
  }

  Future<_Launch> prepare(Directory data, String capture) async {
    final env = Map<String, String>.of(Platform.environment);
    if (Platform.isLinux) {
      env['CONFIGURATION_DIRECTORY'] = data.path;
      env['SUNSHINE_MIGRATE_CONFIG'] = '0';
      env.remove('QT_PLUGIN_PATH');
      env.remove('QT_QPA_PLATFORM_PLUGIN_PATH');
      final state = await stateDirectory(data).create();
      if (capture.isEmpty || capture == 'kms') {
        final kms = (await LinuxKms.run(KmsAction.status)).forCapture(capture);
        if (kms != null) {
          env.remove('LD_LIBRARY_PATH');
          env.remove('LD_PRELOAD');
          return _Launch(_file(kms, 'usr/bin/sunshine'), kms, state, env, privilegedHost: true);
        }
      }
      env['LD_LIBRARY_PATH'] = _directory(root, 'usr/lib').path;
      return _Launch(executable, root, state, env);
    }
    if (Platform.isMacOS) {
      env['HOME'] = data.path;
      return _Launch(executable, executable.parent,
          await _directory(data, '.config/sunshine').create(recursive: true), env);
    }
    // The Windows build derives appdata from the module location. Run our own
    // writable portable copy. Sunshine's NVIDIA undo state is also redirected.
    final portable = await _directory(data, 'portable').create();
    final programData = await _directory(data, 'program-data').create();
    env.removeWhere((key, _) => key.toLowerCase() == 'programdata');
    env['ProgramData'] = programData.path;
    final runtime = await executable.copy(_file(portable, 'sunshine.exe').path);
    final zlib = _file(root, 'zlib1.dll');
    await zlib.copy(_file(portable, 'zlib1.dll').path);
    final assets = _directory(portable, 'assets');
    if (await assets.exists()) await assets.delete(recursive: true);
    await _copyAssets(_directory(root, 'assets'), assets);
    final state = await _directory(portable, 'config').create();
    // Sunshine's assets are relative to the working directory.
    return _Launch(runtime, portable, state, env);
  }

  static Future<void> _copyAssets(Directory source, Directory target) async {
    await target.create();
    await for (final item in source.list(followLinks: false)) {
      final name = item.uri.pathSegments.where((part) => part.isNotEmpty).last;
      if (item is Directory) {
        await _copyAssets(item, _directory(target, Uri.encodeComponent(name)));
      } else if (item is File) {
        await item.copy(_file(target, Uri.encodeComponent(name)).path);
      }
    }
  }
}

class _Launch {
  const _Launch(this.executable, this.workingDirectory, this.state, this.environment,
      {this.privilegedHost = false});

  final bool privilegedHost;

  final File executable;
  final Directory workingDirectory;
  final Directory state;
  final Map<String, String> environment;
}

class _HostProcess {
  _HostProcess(this.process, this.authorization, this.basePort, {required this.kms}) {
    final output = process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen((line) {
          _record('$line\n');
          // Pinned Sunshine control-channel events (not app launch/quit:
          // the Desktop app can remain running across stream resumes).
          if (line.endsWith('Info: CLIENT CONNECTED')) {
            _streaming = true;
            unawaited(tools?.connected());
          } else if (line.endsWith('Info: CLIENT DISCONNECTED') ||
              line.endsWith(': Ping Timeout') || line.endsWith('Info: Process terminated')) {
            _streaming = false;
            tools?.disconnect();
          }
        });
    final errors = process.stderr.transform(const Utf8Decoder(allowMalformed: true)).listen(_record);
    unawaited(process.stdin.done.then<void>((_) {}, onError: (Object _) {}));
    // The exit code can arrive before the capture diagnostic on the pipes.
    final logs = Platform.isMacOS || kms
        ? Future.wait([output.asFuture<void>(), errors.asFuture<void>()])
        : null;
    exited = process.exitCode.then((code) async {
      if (logs != null && !_stopping) {
        // A launched application may still hold one of the inherited pipes.
        await logs.timeout(const Duration(milliseconds: 300), onTimeout: () => []);
      }
      return exitCode = code;
    });
  }

  final Process process;
  final String authorization;
  final bool kms;
  final int basePort;
  late final Future<int> exited;
  HttpClient? api;
  SessionTools? tools;
  int? exitCode;
  String _output = '';
  bool _stopping = false;
  String? _captureError;
  bool _streaming = false;

  void attachTools(SessionTools channel) {
    tools = channel;
    // Sunshine can accept a stream before the companion finishes binding.
    if (_streaming) unawaited(channel.connected());
  }

  void _record(String data) {
    _output += data;
    if (_captureError != HostRuntime.screenRecordingDenied) {
      _captureError = HostRuntime.captureFailure(_output, kms: kms) ?? _captureError;
    }
    if (_output.length > 8192) _output = _output.substring(_output.length - 8192);
  }

  void checkCapture() {
    if (_captureError case final message?) throw StateError(message);
  }

  String get diagnostic {
    for (final line in _output.split('\n').reversed) {
      if (line.contains('Fatal:') || line.contains('could not load') || line.contains('error while loading shared libraries')) {
        return '\n${line.trim()}';
      }
    }
    return '';
  }

  String exitMessage(int code) => _captureError ?? 'Sunshine 主机已退出（$code）$diagnostic';

  void pinCertificate(List<int> expected) {
    api = HttpClient(context: SecurityContext(withTrustedRoots: false))
      ..findProxy = ((_) => 'DIRECT')
      ..connectionTimeout = const Duration(milliseconds: 700)
      ..badCertificateCallback = (cert, host, port) => host == '127.0.0.1' &&
          port == basePort + 1 && listEquals(cert.der, expected);
  }

  Future<Map<String, dynamic>> request(
    String method,
    String path, {
    Map<String, Object>? payload,
    Duration timeout = const Duration(seconds: 4),
  }) {
    HttpClientRequest? pending;
    var expired = false;
    final client = api;
    if (client == null) {
      throw StateError('Sunshine 管理接口未就绪');
    }
    return (() async {
      final request = pending = await client.openUrl(
        method,
        Uri(scheme: 'https', host: '127.0.0.1',
            port: basePort + 1, path: path),
      );
      if (expired) {
        request.abort();
        throw TimeoutException('Sunshine 管理接口请求超时', timeout);
      }
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, authorization);
      if (payload != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(payload));
      }
      final response = await request.close();
      final body = await utf8.decoder.bind(response).join();
      if (response.statusCode != HttpStatus.ok) {
        throw StateError('Sunshine 管理接口返回 HTTP ${response.statusCode}');
      }
      return jsonDecode(body) as Map<String, dynamic>;
    })().timeout(timeout, onTimeout: () {
      expired = true;
      pending?.abort();
      throw TimeoutException('Sunshine 管理接口请求超时', timeout);
    });
  }

  void requestStop() {
    if (_stopping) return;
    _stopping = true;
    api?.close(force: true);
    unawaited(process.stdin.close().then<void>((_) {}, onError: (Object _) {}));
  }

  Future<void> shutdown() async {
    requestStop();
    await tools?.close();
    try {
      await exited.timeout(const Duration(seconds: 8));
    } on TimeoutException {
      process.kill(ProcessSignal.sigterm);
      try {
        await exited.timeout(const Duration(seconds: 2));
      } on TimeoutException {
        if (!Platform.isWindows) {
          process.kill(ProcessSignal.sigkill);
          await exited.timeout(
            const Duration(seconds: 2),
            onTimeout: () => -1,
          );
        }
      }
    }
  }
}
