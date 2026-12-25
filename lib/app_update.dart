import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:pub_semver/pub_semver.dart';

const _repository = 'lhx-666-cool/sm_remote';
final releasesPage = Uri.https('github.com', '/$_repository/releases/latest');
final _latestRelease = Uri.https(
  'api.github.com',
  '/repos/$_repository/releases/latest',
);

class AppUpdate {
  const AppUpdate(this.current, this.latest);

  final Version current;
  final Version latest;
  bool get available => latest > current;

  static Future<AppUpdate> check({
    Duration timeout = const Duration(seconds: 10),
  }) async {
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
      ).wait.timeout(timeout);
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
          return AppUpdate(current, latest);
        }
      }
      throw const FormatException('GitHub 未返回有效的正式版');
    } finally {
      client.close();
    }
  }
}
