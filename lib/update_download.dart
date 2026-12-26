import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'app_update.dart';

/// One download owns one private directory until the installer takes a copy.
class UpdateDownload {
  UpdateDownload(this.asset);

  final UpdateAsset asset;
  File? _file;
  File? get file => _file;
  bool get cancelled => _abort.isCompleted;
  final _abort = Completer<void>();
  static const _timeout = Duration(seconds: 30);

  void cancel() {
    if (!_abort.isCompleted) _abort.complete();
  }

  void _checkCancelled() {
    if (_abort.isCompleted) throw http.RequestAbortedException(asset.url);
  }

  Future<http.StreamedResponse> _open(http.Client client) async {
    var url = asset.url;
    for (var redirects = 0; redirects <= 5; redirects++) {
      _checkCancelled();
      final request =
          http.AbortableRequest('GET', url, abortTrigger: _abort.future)
            ..followRedirects = false
            ..headers['User-Agent'] = 'sm_remote'
            ..headers['Accept'] = 'application/octet-stream';
      final response = await client.send(request).timeout(_timeout);
      if (response.statusCode == HttpStatus.ok) return response;
      await response.stream.listen(null).cancel();
      final location = response.headers['location'];
      if (location == null ||
          !const [301, 302, 303, 307, 308].contains(response.statusCode)) {
        throw http.ClientException('GitHub HTTP ${response.statusCode}');
      }
      url = url.resolve(location);
      if (url.scheme != 'https' ||
          url.userInfo.isNotEmpty ||
          url.port != 443 ||
          (url.host != 'github.com' &&
              !url.host.endsWith('.githubusercontent.com'))) {
        throw const FormatException('下载地址不属于 GitHub，已停止更新。');
      }
    }
    throw const FormatException('下载地址重定向次数过多。');
  }

  Future<File> run(void Function(int bytes) onProgress) async {
    var root = Directory.systemTemp;
    if (Platform.isAndroid) {
      root = await Directory.fromUri(root.uri.resolve('sm-updates')).create();
      // Android can kill the updating process as soon as the APK is installed.
      await for (final entry in root.list(followLinks: false)) {
        if (entry is Directory &&
            entry.path.startsWith('${root.path}/sm-update-')) {
          await _remove(entry);
        }
      }
    }
    final directory = await root.createTemp('sm-update-');
    final file = File.fromUri(directory.uri.resolve(asset.name));
    final client = http.Client();
    try {
      final response = await _open(client);
      if (response.contentLength != null &&
          response.contentLength != asset.size) {
        await response.stream.listen(null).cancel();
        throw const FormatException('安装包大小与发布信息不符。');
      }
      var received = 0;
      final output = await file.open(mode: FileMode.write);
      try {
        await for (final chunk in response.stream.timeout(_timeout)) {
          _checkCancelled();
          received += chunk.length;
          if (received > asset.size) {
            throw const FormatException('安装包超出预期大小。');
          }
          await output.writeFrom(chunk);
          onProgress(received);
        }
      } finally {
        await output.close();
      }
      _checkCancelled();
      if (received != asset.size) throw const FormatException('安装包下载不完整。');
      final hash = await _hash(file);
      _checkCancelled();
      if (hash != asset.digest) {
        throw const FormatException('安装包 SHA-256 校验失败，已取消安装。');
      }
      _file = file;
      return file;
    } catch (_) {
      await _remove(directory);
      rethrow;
    } finally {
      client.close();
    }
  }

  // Hash the actual file off the UI isolate, including large desktop bundles.
  static Future<String> _hash(File file) => Isolate.run(() async {
    return (await sha256.bind(file.openRead()).single).toString();
  });

  Future<void> discard() async {
    cancel();
    final file = _file;
    _file = null;
    if (file != null) await _remove(file.parent);
  }

  static Future<void> _remove(Directory directory) async {
    try {
      await directory.delete(recursive: true);
    } on FileSystemException {
      // Cleanup must not mask a download failure or prevent an installer handoff.
    }
  }
}
