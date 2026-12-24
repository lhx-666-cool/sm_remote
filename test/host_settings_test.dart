import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sm_remote/autostart.dart';
import 'package:sm_remote/host_settings.dart';

void main() {
  test(
    'imports only safe scalar settings and falls back on unsupported values',
    () {
      final settings = HostSettings.fromJson({
        'name': 'Workstation\norigin_web_ui_allowed = wan',
        'capture': 'unsupported',
        'outputName': '  DP-1  ',
        'encoder': 'software',
        'audioSink': '[unclosed list',
        'maxBitrate': -1000,
      });
      final config = settings.sunshineOptions().split('\n');
      expect(
        config,
        containsAll([
          'sunshine_name = ${HostSettings.defaultName}',
          'output_name = DP-1',
          'encoder = software',
          'max_bitrate = 0',
        ]),
      );
      expect(
        config.where(
          (line) =>
              RegExp(r'^(capture|audio_sink|origin_web_ui_allowed)\s*=')
                  .hasMatch(line),
        ),
        isEmpty,
      );
    },
  );

  test(
    'disabled audio and mouse do not leave stale capture or touch enabled',
    () {
      final settings = HostSettings.fromJson({
        'maxBitrate': 20000,
        'av1': false,
        'keyboard': false,
        'mouse': false,
        'audioSink': 'USB Audio',
        'streamAudio': false,
      });
      final config = settings.sunshineOptions().split('\n');
      expect(
        config,
        containsAll([
          'stream_audio = disabled',
          'keyboard = disabled',
          'mouse = disabled',
          'native_pen_touch = disabled',
          'max_bitrate = 20000',
          'av1_mode = 1',
          'lan_encryption_mode = 2',
        ]),
      );
      expect(config.where((line) => line.startsWith('audio_sink')), isEmpty);
    },
  );

  test('renaming changes the advertised name without losing host settings', () {
    final settings = HostSettings.fromJson({
      'name': '  书房电脑  ',
      'port': 48989,
      'autoStartHost': true,
    });
    expect(settings.displayName, '书房电脑');
    expect(
      settings.sunshineOptions().split('\n'),
      contains('sunshine_name = 书房电脑'),
    );
    final reset = settings.copyWith(name: '');
    expect(reset.displayName, HostSettings.defaultName);
    expect(reset.port, 48989);
    expect(reset.autoStartHost, isTrue);
  });

  test('accepts kms capture option on Linux', () {
    final settings = HostSettings.fromJson({'capture': 'kms'});
    if (HostSettings.captureOptions.containsKey('kms')) {
      expect(settings.capture, 'kms');
      expect(settings.sunshineOptions().split('\n'), contains('capture = kms'));
    }
  });

  test(
    'host port validates safe Sunshine range and falls back on out-of-range',
    () {
      expect(HostSettings.validatePort('47989'), isNull);
      expect(HostSettings.validatePort('48989'), isNull);
      expect(HostSettings.validatePort('80'), isNotNull);
      expect(HostSettings.validatePort('65530'), isNotNull);

      final valid = HostSettings.fromJson({'port': 48989});
      expect(valid.port, 48989);
      final invalid = HostSettings.fromJson({'port': 999});
      expect(invalid.port, HostSettings.defaultPort);
    },
  );

  test(
    'quick apps serialize to valid Sunshine apps.json while keeping Desktop',
    () {
      final settings = HostSettings.fromJson({
        'quickApps': [
          {'name': 'Desktop', 'cmd': 'ignored'},
          {'name': 'Terminal', 'cmd': 'konsole'},
          {'name': 'Bad\nName', 'cmd': 'echo'},
        ],
      });
      expect(settings.quickApps.length, 1);
      expect(settings.quickApps.single.name, 'Terminal');
      final decoded = jsonDecode(settings.appsJson()) as Map<String, dynamic>;
      final apps = decoded['apps'] as List<dynamic>;
      expect(apps.length, 2);
      expect((apps[0] as Map)['name'], 'Desktop');
      expect((apps[1] as Map)['name'], 'Terminal');
      expect((apps[1] as Map)['detached'], ['konsole']);
    },
  );

  test(
    'Linux Exec preserves special characters through desktop entry parsing',
    () {
      final entry = AutoStart.buildDesktopEntry(r'/opt/远程 100%/$pc/"a"/a\b');
      expect(
        entry.split('\n'),
        contains(
          r'Exec=/usr/bin/env -- "/opt/远程 100%%/\\$pc/\\"a\\"/a\\\\b" --autostart',
        ),
      );
    },
  );

  test(
    'autoStartHost defaults false and AutoStart formats valid OS entries',
    () {
      expect(const HostSettings().autoStartHost, isFalse);
      expect(
        HostSettings.fromJson({'autoStartHost': true}).autoStartHost,
        isTrue,
      );

      final desktop = AutoStart.buildDesktopEntry('/opt/sm remote/sm_remote');
      expect(desktop, contains('Exec="/opt/sm remote/sm_remote" --autostart'));
      expect(desktop, contains('X-GNOME-Autostart-enabled=true'));

      final plist = AutoStart.buildLaunchAgentPlist(
        '/Applications/SM&Remote.app/Contents/MacOS/sm_remote',
      );
      expect(plist, contains('<key>RunAtLoad</key>'));
      expect(plist, contains('SM&amp;Remote.app'));
      expect(plist, contains('<string>--autostart</string>'));

      expect(
        AutoStart.buildWindowsRunCommand(
          r'C:\Program Files\SM Remote\sm_remote.exe',
        ),
        r'"C:\Program Files\SM Remote\sm_remote.exe" --autostart',
      );
    },
  );
}
