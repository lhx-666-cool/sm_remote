import 'dart:io';

import 'package:xml/xml.dart';

/// Manages per-user OS login autostart registration on desktop platforms.
abstract final class AutoStart {
  static const _linuxDesktopId = 'sm-remote.desktop';
  static const _macLabel = 'dev.smremote.sm_remote';
  static const _windowsRegKey =
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
  static const _windowsValueName = 'SM Remote';

  static bool get isSupported =>
      Platform.isLinux || Platform.isWindows || Platform.isMacOS;

  /// Returns whether OS login autostart is currently enabled for this user.
  static Future<bool> isEnabled() async {
    if (Platform.isLinux) {
      return _linuxDesktopFile().exists();
    }
    if (Platform.isMacOS) {
      return _macPlistFile().exists();
    }
    if (Platform.isWindows) {
      try {
        final result = await Process.run('reg', [
          'query',
          _windowsRegKey,
          '/v',
          _windowsValueName,
        ]);
        return result.exitCode == 0;
      } on ProcessException {
        return false;
      }
    }
    return false;
  }

  /// Registers or removes the OS login autostart entry for the current user.
  static Future<void> setEnabled(bool enabled) async {
    if (!isSupported) {
      throw UnsupportedError('当前平台不支持开机自启');
    }
    final executable = Platform.resolvedExecutable;
    if (Platform.isLinux) {
      final file = _linuxDesktopFile();
      if (enabled) {
        await file.parent.create(recursive: true);
        await file.writeAsString(buildDesktopEntry(executable), flush: true);
      } else if (await file.exists()) {
        await file.delete();
      }
      return;
    }
    if (Platform.isMacOS) {
      final file = _macPlistFile();
      if (enabled) {
        await file.parent.create(recursive: true);
        await file.writeAsString(buildLaunchAgentPlist(executable), flush: true);
      } else if (await file.exists()) {
        await file.delete();
      }
      return;
    }
    if (Platform.isWindows) {
      final result = enabled
          ? await Process.run('reg', [
              'add',
              _windowsRegKey,
              '/v',
              _windowsValueName,
              '/t',
              'REG_SZ',
              '/d',
              buildWindowsRunCommand(executable),
              '/f',
            ])
          : await Process.run('reg', [
              'delete',
              _windowsRegKey,
              '/v',
              _windowsValueName,
              '/f',
            ]);
      if (result.exitCode != 0 && (enabled || await isEnabled())) {
        final details = '${result.stderr}'.trim();
        throw StateError(details.isEmpty ? '更新 Windows 开机自启注册表失败' : details);
      }
    }
  }

  static File _linuxDesktopFile() {
    final env = Platform.environment;
    final xdg = env['XDG_CONFIG_HOME'];
    final home = env['HOME'];
    final configBase = (xdg != null && xdg.startsWith('/'))
        ? xdg
        : (home != null && home.isNotEmpty)
        ? '$home/.config'
        : throw StateError('无法定位用户配置目录 (~/.config)');
    return File('$configBase/autostart/$_linuxDesktopId');
  }

  static File _macPlistFile() {
    final home = Platform.environment['HOME'];
    if (home == null || home.isEmpty) {
      throw StateError('无法定位用户主目录');
    }
    return File('$home/Library/LaunchAgents/$_macLabel.plist');
  }

  /// Formats an XDG `.desktop` autostart file using desktop-entry Exec quoting.
  static String buildDesktopEntry(String executable) {
    final escaped = executable
        .replaceAll(r'\', r'\\')
        .replaceAll('"', r'\"')
        .replaceAll(r'$', r'\$')
        .replaceAll('`', r'\`');
    return '[Desktop Entry]\n'
        'Type=Application\n'
        'Version=1.0\n'
        'Name=SM 远程\n'
        'Comment=SM Remote Desktop Host\n'
        'Exec="$escaped" --autostart\n'
        'Terminal=false\n'
        'Categories=Network;RemoteAccess;\n'
        'X-GNOME-Autostart-enabled=true\n';
  }

  /// Formats a macOS `LaunchAgents` property list file safely via XmlBuilder.
  static String buildLaunchAgentPlist(String executable) {
    final builder = XmlBuilder();
    builder.processing('xml', 'version="1.0" encoding="UTF-8"');
    builder.doctype(
      'plist',
      publicId: '-//Apple//DTD PLIST 1.0//EN',
      systemId: 'http://www.apple.com/DTDs/PropertyList-1.0.dtd',
    );
    builder.element(
      'plist',
      attributes: const {'version': '1.0'},
      nest: () {
        builder.element(
          'dict',
          nest: () {
            builder.element('key', nest: 'Label');
            builder.element('string', nest: _macLabel);
            builder.element('key', nest: 'ProgramArguments');
            builder.element(
              'array',
              nest: () {
                builder.element('string', nest: executable);
                builder.element('string', nest: '--autostart');
              },
            );
            builder.element('key', nest: 'RunAtLoad');
            builder.element('true');
            builder.element('key', nest: 'ProcessType');
            builder.element('string', nest: 'Interactive');
          },
        );
      },
    );
    return '${builder.buildDocument().toXmlString(pretty: true)}\n';
  }

  /// Formats the quoted Windows Run registry command string.
  static String buildWindowsRunCommand(String executable) {
    final clean = executable.replaceAll('"', '');
    return '"$clean" --autostart';
  }
}
