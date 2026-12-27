import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/foundation.dart' show kReleaseMode, visibleForTesting;

const _linuxParts = ['data', 'lib', 'libexec', 'sm_remote'];
const _app = 'sm_remote.app';
const _macBinary = '$_app/Contents/MacOS/sm_remote';

Never _manual(String reason) => throw StateError('$reason，请手动安装更新');

Future<void> installUnixUpdate(
  File package, {
  required String? appImage,
  required Future<void> Function() beforeRestart,
}) async {
  if (!kReleaseMode || (!Platform.isLinux && !Platform.isMacOS)) {
    _manual('仅支持更新已安装的正式版');
  }
  await startUnixInstaller(
    package,
    executable: Platform.resolvedExecutable,
    appImage: appImage,
    beforeRestart: beforeRestart,
    parentPid: pid,
    mode: ProcessStartMode.detached,
  );
}

@visibleForTesting
Future<Process> startUnixInstaller(
  File package, {
  required String executable,
  required String? appImage,
  required Future<void> Function() beforeRestart,
  required int parentPid,
  required ProcessStartMode mode,
}) async {
  final mac = Platform.isMacOS;
  final target = File(appImage ?? executable);
  final root = mac ? target.parent.parent.parent.parent : target.parent;
  final parts = mac
      ? const [_app]
      : appImage == null
      ? _linuxParts
      : [target.uri.pathSegments.last];
  Directory? stage;
  try {
    late final List<String> args;
    late final String stamp;
    try {
      await _checkLocation(root, executable, appImage);
      stage = await root.createTemp('.sm-remote-update-');
      final next = await Directory('${stage.path}/new').create();
      await Directory('${stage.path}/old').create();
      if (mac) {
        final installed = '${root.path}/$_app';
        await _verifyApp(installed);
        await _extractDmg(package, next);
        await verifyMacUpdateIdentity(installed, '${next.path}/$_app');
      } else if (appImage != null) {
        await _verifyElf(target, image: true);
        final copy = await package.copy('${next.path}/${parts.single}');
        await _verifyElf(copy, image: true);
        await _run('/bin/chmod', ['755', copy.path], '无法设置 AppImage 执行权限');
      } else {
        await _extractBundle(package, root, next);
      }
      args = [
        '-c',
        _replace,
        'sm-remote-update',
        root.path,
        stage.path,
        mac ? _macBinary : parts.last,
        mac ? 'mac' : 'linux',
      ];
      stamp = await _run('/bin/sh', [
        ...args,
        '',
        '',
        ...parts,
      ], '安装位置不可写或程序不可执行');
    } on FileSystemException {
      _manual('无法准备更新，请检查安装路径、写入权限和剩余空间');
    }

    await beforeRestart();
    try {
      return await Process.start(
        '/bin/sh',
        [...args, '$parentPid', stamp.trimRight(), ...parts],
        workingDirectory: root.path,
        mode: mode,
        includeParentEnvironment: false,
        environment: Map.of(Platform.environment)
          ..remove('APPIMAGE')
          ..remove('APPDIR')
          ..remove('ARGV0')
          ..remove('OWD')
          ..remove('BASH_ENV')
          ..remove('ENV')
          ..remove('CDPATH'),
      );
    } on ProcessException {
      _manual('无法启动更新程序');
    }
  } catch (_) {
    // Until handoff the installed files are untouched. Preserve callback errors.
    try {
      await stage?.delete(recursive: true);
    } on FileSystemException {
      // Best effort if the installation directory became inaccessible.
    }
    rethrow;
  }
}

Future<void> _checkLocation(
  Directory root,
  String executable,
  String? appImage,
) async {
  final path = root.path;
  if (Platform.isMacOS) {
    if (path.contains('/AppTranslocation/') || path.startsWith('/Volumes/')) {
      _manual('请先将 SM 远程移入“应用程序”文件夹并重新打开');
    }
    if (executable != '$path/$_macBinary' ||
        (path != '/Applications' &&
            path != '${Platform.environment['HOME']}/Applications')) {
      _manual('仅支持更新“应用程序”文件夹中的 $_app');
    }
  } else if (!Platform.isLinux ||
      !executable.endsWith('/sm_remote') ||
      path == '/' ||
      RegExp(
        r'^/(usr|etc|bin|sbin|lib\d*|var|opt|snap|nix|app|proc|sys|dev|run)(/|$)',
      ).hasMatch(path) ||
      (appImage == null &&
          (path == Platform.environment['HOME'] ||
              path.contains('/build/linux/') ||
              path.contains('/.mount_')))) {
    _manual('仅支持更新独立安装的 Linux 正式版');
  }
  if (await File(executable).resolveSymbolicLinks() != executable ||
      (appImage != null &&
          await File(appImage).resolveSymbolicLinks() != appImage) ||
      (await root.stat()).mode & 2 != 0) {
    _manual('安装路径包含链接或目录权限不安全');
  }
}

Future<String> _run(String command, List<String> args, String error) async {
  try {
    final result = await Process.run(
      command,
      args,
      includeParentEnvironment: false,
      environment: const {'PATH': '/usr/bin:/bin', 'LC_ALL': 'C'},
      stderrEncoding: null,
    );
    if (result.exitCode != 0) _manual(error);
    return result.stdout as String;
  } on ProcessException {
    _manual(error);
  }
}

Future<void> _verifyElf(File file, {bool image = false}) async {
  const error = '程序格式或架构不匹配';
  if (await FileSystemEntity.type(file.path, followLinks: false) !=
      FileSystemEntityType.file) {
    _manual(error);
  }
  final input = await file.open();
  try {
    final h = await input.read(20);
    // ELF64, little endian, with the type-2 AppImage marker in EI_PAD.
    if (h.length != 20 ||
        h[0] != 0x7f ||
        h[1] != 0x45 ||
        h[2] != 0x4c ||
        h[3] != 0x46 ||
        h[4] != 2 ||
        h[5] != 1 ||
        h[6] != 1 ||
        (image && (h[8] != 0x41 || h[9] != 0x49 || h[10] != 2)) ||
        h[18] != (Abi.current() == Abi.linuxArm64 ? 183 : 62) ||
        h[19] != 0) {
      _manual(error);
    }
  } finally {
    await input.close();
  }
}

Future<void> _extractBundle(
  File package,
  Directory root,
  Directory next,
) async {
  // CI archives `.` with GNU tar. Inspect types as well as names before
  // extraction so links, devices and duplicate destinations are never used.
  const error = 'Linux 更新包目录结构异常';
  final listing = await _run('/bin/tar', [
    '-tvzf',
    package.path,
    '--numeric-owner',
    '--quoting-style=escape',
  ], '无法读取 Linux 更新包');
  final entry = RegExp(
    r'^([d-])[rwx-]{9}\s+\S+\s+\d+\s+\S+\s+\S+\s+\./([^\\]*)$',
  );
  final manifest = <String, bool>{};
  for (final line in const LineSplitter().convert(listing)) {
    final match = entry.firstMatch(line);
    if (match == null) _manual(error);
    final directory = match[1] == 'd';
    final name = match[2]!;
    if (directory && name.isEmpty) continue;
    if (directory != name.endsWith('/')) _manual(error);
    final path = directory ? name.substring(0, name.length - 1) : name;
    final segments = path.split('/');
    if (!_linuxParts.contains(segments.first) ||
        segments.any((s) => s.isEmpty || s == '.' || s == '..') ||
        manifest.containsKey(path)) {
      _manual(error);
    }
    manifest[path] = directory;
  }

  // Only swap the four bundle entries. A shared data/lib/libexec tree might
  // contain user files, so refuse to discard anything absent from the release.
  for (final name in _linuxParts.take(3)) {
    final dir = Directory('${root.path}/$name');
    if (await FileSystemEntity.type(dir.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      _manual('安装目录不完整或包含链接');
    }
    await for (final old in dir.list(recursive: true, followLinks: false)) {
      final relative = old.path.substring(root.path.length + 1);
      if (old is Link || manifest[relative] != (old is Directory)) {
        _manual('安装目录包含无法安全替换的文件');
      }
    }
  }
  await _run('/bin/tar', [
    '-xzf',
    package.path,
    '-C',
    next.path,
    '--no-same-owner',
    '--no-same-permissions',
    '--no-overwrite-dir',
  ], '无法解压 Linux 更新包');
  // Older installations predate the bundled KMS installer.
  await _verifyElf(File('${next.path}/libexec/sunshine/sm-kms'));
  for (final dir in [root, next]) {
    await _verifyElf(File('${dir.path}/sm_remote'));
    for (final file in const [
      'lib/libapp.so',
      'lib/libflutter_linux_gtk.so',
      'data/icudtl.dat',
      'data/flutter_assets/AssetManifest.bin',
      'libexec/moonlight/usr/bin/moonlight',
      'libexec/sunshine/usr/bin/sunshine',
      'libexec/sunshine/sm-host-supervisor',
      'libexec/sunshine/sm-privacy',
    ]) {
      final info = await File('${dir.path}/$file').stat();
      if (info.type != FileSystemEntityType.file || info.size == 0) {
        _manual('Linux 程序文件不完整');
      }
    }
  }
}

// macOS tracks privacy grants against the installed code's designated
// requirement. Let codesign evaluate it so certificate renewal still works.
@visibleForTesting
Future<void> verifyMacUpdateIdentity(
  String installed,
  String replacement,
) async {
  const error = '无法确认当前 macOS 应用的签名身份';
  final ProcessResult info;
  try {
    info = await Process.run('/usr/bin/codesign', [
      '--display',
      '--verbose=2',
      '-r-',
      installed,
    ]);
  } on ProcessException {
    _manual(error);
  }
  if (info.exitCode != 0) _manual(error);
  final requirement = macUpdateRequirement('${info.stdout}\n${info.stderr}');
  if (requirement == null) return;
  await _run('/usr/bin/codesign', [
    '--verify',
    '--strict',
    '-R=$requirement',
    replacement,
  ], '新版与已安装版本的签名身份不一致，无法沿用录屏授权');
}

@visibleForTesting
String? macUpdateRequirement(String signingInfo) {
  // An old ad hoc build can migrate to a persistent signing identity once.
  // A self-signed certificate has a real requirement even without a Team ID.
  if (const LineSplitter().convert(signingInfo).contains('Signature=adhoc')) {
    return null;
  }
  final requirement = RegExp(
    r'^#?\s*designated => (.+)$',
    multiLine: true,
  ).firstMatch(signingInfo)?[1]?.trim();
  if (requirement == null || requirement.isEmpty) {
    _manual('无法读取当前 macOS 应用的签名要求');
  }
  return requirement;
}

Future<void> _verifyApp(String app) async {
  const error = 'macOS 应用签名或标识不匹配';
  await _run('/usr/bin/codesign', [
    '--verify',
    '--deep',
    '--strict',
    app,
  ], error);
  final arch = Abi.current() == Abi.macosArm64 ? 'arm64' : 'x86_64';
  final binary = await _run('/usr/bin/file', [
    '-b',
    '$app/Contents/MacOS/sm_remote',
  ], error);
  if (!binary.contains('Mach-O') || !binary.contains(arch)) {
    _manual('macOS 程序架构不匹配');
  }
  for (final item in const {
    'CFBundleIdentifier': 'dev.smremote.smRemote',
    'CFBundleExecutable': 'sm_remote',
  }.entries) {
    final value = await _run('/usr/libexec/PlistBuddy', [
      '-c',
      'Print :${item.key}',
      '$app/Contents/Info.plist',
    ], error);
    if (value.trim() != item.value) _manual(error);
  }
}

Future<void> _extractDmg(File package, Directory next) async {
  final mount = await Directory.systemTemp.createTemp('sm-remote-dmg-');
  try {
    await _run('/usr/bin/hdiutil', [
      'attach',
      '-readonly',
      '-nobrowse',
      '-noautoopen',
      '-mountpoint',
      mount.path,
      package.path,
    ], '无法挂载更新映像');
    try {
      final app = '${mount.path}/$_app';
      if (await FileSystemEntity.type(app, followLinks: false) !=
          FileSystemEntityType.directory) {
        _manual('更新映像缺少 $_app');
      }
      await _run('/usr/bin/ditto', [app, '${next.path}/$_app'], '无法复制新版应用');
    } finally {
      await _run('/usr/bin/hdiutil', ['detach', mount.path], '无法卸载更新映像');
    }
  } finally {
    if (await mount.exists()) await mount.delete();
  }
  await _verifyApp('${next.path}/$_app');
}

// The same preflight runs before host shutdown and again after parent exit.
// All paths are positional arguments. Keep the backup if recovery itself fails.
const _replace = r'''
root=$1 stage=$2 exe=$3 system=$4 parent=$5 expected=$6
shift 6
new=$stage/new old=$stage/old lock=$root/.sm-remote-installing
inspect() {
  [ -w "$root" ] && [ -f "$root/$exe" ] && [ -x "$root/$exe" ] &&
    [ ! -L "$new/$exe" ] && [ -f "$new/$exe" ] && [ -x "$new/$exe" ] || return 1
  for name do
    file=$root/$name
    [ ! -L "$file" ] && [ -O "$file" ] && [ -w "$file" ] &&
      [ ! -L "$new/$name" ] && [ -e "$new/$name" ] || return 1
    if [ "$system" = mac ]; then
      /usr/bin/stat -f '%d:%i:%m:%z' "$file" "$new/$name" || return 1
    else
      /usr/bin/stat -c '%d:%i:%Y:%s' "$file" "$new/$name" || return 1
    fi
  done
}
if [ -z "$parent" ]; then
  [ ! -e "$lock" ] && [ ! -L "$lock" ] && inspect "$@"
  exit $?
fi
move() {
  [ ! -e "$2" ] && [ ! -L "$2" ] || return 1
  if [ "$system" = mac ]; then /bin/mv -n "$1" "$2"
  else /bin/mv -nT "$1" "$2"; fi && [ ! -e "$1" ]
}
launch() {
  if [ "$system" = mac ]; then /usr/bin/open -n "$root/sm_remote.app"; return; fi
  "$root/$exe" &
  child=$!
  /bin/sleep 1
  kill -0 "$child" 2>/dev/null || wait "$child"
}
rollback() {
  failed=0
  for name do
    [ -e "$old/$name" ] || continue
    if [ ! -e "$new/$name" ] && ! move "$root/$name" "$new/$name"; then
      failed=1
      continue
    fi
    move "$old/$name" "$root/$name" || failed=1
  done
  [ "$failed" = 0 ] || return 1
  /bin/rm -rf "$stage"
  launch
}
tries=30
while kill -0 "$parent" 2>/dev/null; do
  if [ "$tries" -eq 0 ]; then /bin/rm -rf "$stage"; exit 1; fi
  tries=$((tries - 1))
  /bin/sleep 1
done
[ . -ef "$root" ] && [ ! -L "$stage" ] || exit 1
if ! /bin/mkdir "$lock"; then /bin/rm -rf "$stage"; exit 1; fi
trap '/bin/rmdir "$lock"' EXIT
if ! actual=$(inspect "$@") || [ "$actual" != "$expected" ]; then
  /bin/rm -rf "$stage"
  exit 1
fi
for name do
  if ! move "$root/$name" "$old/$name" || ! move "$new/$name" "$root/$name"; then
    rollback "$@"
    exit 1
  fi
done
if ! launch; then rollback "$@"; exit 1; fi
/bin/rm -rf "$stage"
''';
