import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:pub_semver/pub_semver.dart';

const _repository = 'lhx-666-cool/sm_remote';
final releasesPage = Uri.https('github.com', '/$_repository/releases/latest');
final _latestRelease = Uri.https(
  'api.github.com',
  '/repos/$_repository/releases/latest',
);

// Ignore inherited AppImage variables when launched from another AppImage.
String? get appImagePath {
  if (!Platform.isLinux) return null;
  final path = Platform.environment['APPIMAGE'];
  final mount = Platform.environment['APPDIR'];
  if (path == null ||
      !path.startsWith('/') ||
      mount == null ||
      !mount.startsWith('/') ||
      Platform.resolvedExecutable != '$mount/sm_remote') {
    return null;
  }
  return path;
}

// Match the running ABI, including a 32-bit APK on a 64-bit Android device.
String? updateAssetName(Abi abi, {required bool appImage}) {
  final linuxFormat = appImage ? 'AppImage' : 'tar.gz';
  return switch (abi) {
    Abi.androidArm64 => 'app-arm64-v8a-release.apk',
    Abi.androidArm => 'app-armeabi-v7a-release.apk',
    Abi.androidX64 => 'app-x86_64-release.apk',
    Abi.linuxX64 => 'sm_remote-linux-x64.$linuxFormat',
    Abi.linuxArm64 => 'sm_remote-linux-arm64.$linuxFormat',
    Abi.windowsX64 => 'sm_remote-windows-x64.zip',
    Abi.macosX64 => 'sm_remote-macos-x64.dmg',
    Abi.macosArm64 => 'sm_remote-macos-arm64.dmg',
    _ => null,
  };
}

class UpdateAsset {
  const UpdateAsset._(this.name, this.url, this.size, this.digest);

  final String name;
  final Uri url;
  final int size;
  final String digest;

  bool get isApk => name.endsWith('.apk');

  static UpdateAsset? _select(Object? assets, String tag, Abi abi) {
    final name = updateAssetName(abi, appImage: appImagePath != null);
    if (name == null || assets is! List) return null;
    final url = Uri.https(
      'github.com',
      '/$_repository/releases/download/$tag/$name',
    );
    for (final item in assets) {
      if (item
          case {
            'name': String filename,
            'state': 'uploaded',
            'browser_download_url': String download,
            'size': int size,
            'digest': String hash,
          }
          when filename == name &&
              download == url.toString() &&
              size > 0 &&
              RegExp(r'^sha256:[0-9a-f]{64}$').hasMatch(hash)) {
        return UpdateAsset._(name, url, size, hash.substring(7));
      }
    }
    return null;
  }
}

class AppUpdate {
  const AppUpdate._(this.current, this.latest, this.asset);

  final Version current;
  final Version latest;
  final UpdateAsset? asset;
  bool get available => latest > current;

  static Future<AppUpdate> check({Abi? abi}) async {
    final client = http.Client();
    try {
      final (package, response) = await (
        PackageInfo.fromPlatform(),
        client.get(
          _latestRelease,
          headers: {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'sm_remote',
          },
        ),
      ).wait.timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) {
        throw http.ClientException('GitHub HTTP ${response.statusCode}');
      }
      final release = jsonDecode(utf8.decode(response.bodyBytes));
      if (release case {
        'tag_name': String tag,
        'draft': false,
        'prerelease': false,
      }) {
        // Release tags omit Flutter's platform-specific build number.
        final current = Version.parse(package.version.split('+').first);
        final latest = Version.parse(tag.replaceFirst(RegExp(r'^v'), ''));
        if (!latest.isPreRelease && latest.build.isEmpty) {
          return AppUpdate._(
            current,
            latest,
            latest > current
                ? UpdateAsset._select(
                    release['assets'],
                    tag,
                    abi ?? Abi.current(),
                  )
                : null,
          );
        }
      }
      throw const FormatException('GitHub 未返回有效的正式版');
    } finally {
      client.close();
    }
  }
}
