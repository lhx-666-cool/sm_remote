import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:async/async.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, PlatformException;

import 'host_settings.dart';

/// Optional companion to the pinned Sunshine build. Only enabled Moonlight
/// certificates may open a channel, and only while Sunshine is streaming.
class SessionTools {
  SessionTools._(
    this._settings,
    this._state,
    this._privacyProgram,
    this._changed,
  );

  final HostSettings _settings;
  final Directory _state;
  final File _privacyProgram;
  final void Function() _changed;
  final _context = SecurityContext();
  final _trusted = <String>{};
  final _sessions = <SecureSocket, Future<void>>{};
  final _owners = <int, SecureSocket>{};
  late final SecureServerSocket _server;
  Set<String> _allowed = const {};
  int _generation = 0;
  int _lastDisconnect = 0;
  bool _closed = false;
  bool privacyActive = false;
  bool clipboardActive = false;

  static Future<SessionTools> start(
    HostSettings settings,
    Directory state,
    File privacyProgram,
    void Function() changed,
  ) async {
    final tools = SessionTools._(settings, state, privacyProgram, changed);
    final cert = await File.fromUri(state.uri.resolve('server.crt'))
        .readAsBytes();
    final key = await File.fromUri(state.uri.resolve('server.key'))
        .readAsBytes();
    tools._context
      ..useCertificateChainBytes(cert)
      ..usePrivateKeyBytes(key);
    final port = settings.port + 2;
    try {
      tools._server = await SecureServerSocket.bind(
        InternetAddress.anyIPv4,
        port,
        tools._context,
        requireClientCertificate: true,
      );
    } on SocketException {
      throw StateError('无法监听会话工具端口 TCP $port');
    }
    tools._server.listen(
      tools._accept,
      onError: (Object error) {
        // An unpaired peer or an interrupted TLS handshake is not a session.
        if (error is! IOException) {
          Zone.current.handleUncaughtError(error, StackTrace.current);
        }
      },
    );
    return tools;
  }

  // Sunshine commits the pairing *after* PIN approval. Refresh on the actual
  // connection, not the approval callback. Do not log any clipboard payload.
  Future<void> connected() async {
    final generation = ++_generation;
    final enabled = <String>{};
    try {
      final file = File.fromUri(_state.uri.resolve('pairings.json'));
      final state = jsonDecode(await file.readAsString());
      if (generation != _generation || _closed) return;
      if (state case {'root': {'named_devices': List devices}}) {
        for (final device in devices) {
          if (device case {'cert': String pem, 'enabled': true || 'true'}) {
            final normalized = pem.replaceAll('\r', '').trim();
            if (!_trusted.contains(normalized)) {
              _context.setTrustedCertificatesBytes(
                ascii.encode('$normalized\n'),
              );
              _trusted.add(normalized);
            }
            enabled.add(normalized);
          }
        }
      }
      _allowed = enabled;
    } on Exception {
      // Never continue using stale trust after a failed state read.
      if (generation == _generation) disconnect();
    }
  }

  void disconnect() {
    _lastDisconnect = ++_generation;
    _allowed = const {};
    for (final socket in _sessions.keys) {
      socket.destroy();
    }
  }

  Future<void> close() async {
    _closed = true;
    disconnect();
    await _server.close();
    await Future.wait(_sessions.values);
  }

  void _accept(SecureSocket socket) {
    // A reset can also surface on the write side while awaiting a read.
    unawaited(socket.done.then<void>((_) {}, onError: (Object _) {}));
    final pem = socket.peerCertificate?.pem.replaceAll('\r', '').trim();
    // Check the leaf itself as well as the TLS chain. Revoked roots may still
    // be present in the process-local TLS context until shutdown.
    if (_closed || !_allowed.contains(pem) || _sessions.length >= 6) {
      socket.destroy();
      return;
    }
    _sessions[socket] = _serve(socket).whenComplete(() {
      _sessions.remove(socket);
    });
  }

  // Each feature owns a separate, short-lived TLS lease. Big-endian int32:
  // -1 privacy, -2 clipboard; then 0 heartbeat or positive UTF-8 byte length.
  // Replies: 0 OK, -1 denied, -2 unavailable, -3 busy, or a text frame.
  static const _privacy = -1, _clipboard = -2, _maxBytes = 65536;
  static const _timeout = Duration(seconds: 10);

  Future<void> _serve(SecureSocket socket) async {
    // A buffered frame may still complete after destroy(), even if a new
    // stream has already repopulated the allowlist.
    final generation = _generation;
    bool revoked() => generation < _lastDisconnect;
    final input = ChunkedStreamReader<int>(socket);
    Process? mask;
    _TextClipboard? clipboard;
    int? mode;
    Future<int> header() async {
      final bytes = await input.readBytes(4).timeout(_timeout);
      if (revoked() || bytes.length != 4) {
        throw const SocketException('Channel closed');
      }
      return ByteData.sublistView(bytes).getInt32(0);
    }

    Future<void> reply(int value, [Uint8List? text]) async {
      if (revoked()) throw const SocketException('Channel revoked');
      socket.add((ByteData(4)..setInt32(0, value)).buffer.asUint8List());
      if (text != null) socket.add(text);
      await socket.flush().timeout(_timeout);
    }

    try {
      mode = await header();
      if (!(mode == _privacy && _settings.privacyScreen ||
          mode == _clipboard && _settings.clipboardSync)) {
        await reply(-1);
        return;
      }
      if (_owners.containsKey(mode)) {
        await reply(-3);
        return;
      }
      _owners[mode] = socket;
      String? last;
      if (mode == _privacy) {
        mask = await Process.start(_privacyProgram.path, const []);
        unawaited(mask.stderr.drain<void>());
        unawaited(mask.stdin.done.then<void>((_) {}, onError: (Object _) {}));
        if (revoked()) return;
        final ready = await mask.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .firstOrNull
            .timeout(_timeout);
        if (revoked()) return;
        if (ready != 'OK') {
          await reply(-2);
          return;
        }
        unawaited(mask.exitCode.then((_) => socket.destroy()));
        privacyActive = true;
      } else {
        clipboard = await _TextClipboard.open();
        if (revoked()) return;
        last = await clipboard.read();
        if (revoked()) return;
        clipboardActive = true;
      }
      _changed();
      await reply(0);
      while (true) {
        final length = await header();
        if (length < 0 || length > _maxBytes) return;
        if (clipboard == null) {
          if (length != 0) return;
        } else if (length > 0) {
          final bytes = await input.readBytes(length).timeout(_timeout);
          if (revoked() || bytes.length != length) return;
          final text = utf8.decode(bytes);
          if (text.contains('\x00')) return;
          await clipboard.write(text);
          last = text;
        } else {
          final text = await clipboard.read();
          if (text != last) {
            last = text;
            if (text != null &&
                text.isNotEmpty &&
                text.length <= _maxBytes &&
                !text.contains('\x00')) {
              final bytes = utf8.encode(text);
              if (bytes.length <= _maxBytes) {
                await reply(bytes.length, bytes);
                continue;
              }
            }
          }
        }
        await reply(0);
      }
    } on IOException {
      // Failed handshake, EOF, or the native helper could not be started.
    } on TimeoutException {
      // A stalled peer must not leave the physical displays masked.
    } on FormatException {
      // Reject malformed UTF-8 without disclosing the payload.
    } on DBusMethodResponseException {
      // Desktop clipboard owner exited.
    } on PlatformException {
      // The system clipboard is inaccessible.
    } on StateError {
      // The socket may have been destroyed on revoke during an async read.
      if (!revoked() && mask == null) rethrow;
    } finally {
      socket.destroy();
      if (mask != null) {
        unawaited(
          mask.stdin.close().then<void>((_) {}, onError: (Object _) {}),
        );
        await mask.exitCode;
      }
      if (_owners[mode] == socket) {
        _owners.remove(mode);
        if (mode == _privacy) {
          privacyActive = false;
        } else {
          clipboardActive = false;
        }
        _changed();
      }
      await input.cancel();
      await clipboard?.close();
    }
  }
}

/// A background Wayland window cannot normally read the focused application's
/// clipboard. Use Plasma's clipboard manager when available.
class _TextClipboard {
  _TextClipboard(this._klipper);
  final DBusRemoteObject? _klipper;
  static const _name = 'org.kde.klipper';
  static const _interface = 'org.kde.klipper.klipper';

  static Future<_TextClipboard> open() async {
    if (Platform.isLinux &&
        Platform.environment.containsKey('WAYLAND_DISPLAY')) {
      final bus = DBusClient.session();
      if (await bus.nameHasOwner(_name)) {
        return _TextClipboard(
          DBusRemoteObject(bus, name: _name, path: DBusObjectPath('/klipper')),
        );
      }
      await bus.close();
    }
    return _TextClipboard(null);
  }

  Future<String?> read() async {
    final object = _klipper;
    if (object == null) {
      return (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    }
    final result = await object.callMethod(
      _interface,
      'getClipboardContents',
      const [],
      replySignature: DBusSignature('s'),
    );
    return result.returnValues.single.asString();
  }

  Future<void> write(String text) async {
    final object = _klipper;
    if (object == null) return Clipboard.setData(ClipboardData(text: text));
    await object.callMethod(_interface, 'setClipboardContents', [
      DBusString(text),
    ], replySignature: DBusSignature(''));
  }

  Future<void> close() async => _klipper?.client.close();
}
