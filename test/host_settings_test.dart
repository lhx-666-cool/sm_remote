import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sm_remote/autostart.dart';
import 'package:sm_remote/host_runtime.dart';
import 'package:sm_remote/host_settings.dart';
import 'package:sm_remote/host_settings_ui.dart';
import 'package:sm_remote/host_ui.dart';

class _RunningHost extends HostRuntime {
  @override
  bool running = true;

  @override
  String displayName = '会议室';

  @override
  Future<void> stop() async {
    running = false;
    notifyListeners();
  }

  @override
  Future<void> start() async {
    displayName = HostSettings.defaultName;
    running = true;
    notifyListeners();
  }

  List<HostPeer> requests = const [HostPeer(id: 'request', name: '平板')];
  Future<List<HostPeer>>? delayedPoll;

  @override
  Future<List<HostPeer>> pending() => delayedPoll ?? Future.value(requests);

  @override
  Future<List<HostPeer>> clients() async => const [];

  @override
  Future<bool> cancelPairing(String id) async {
    requests = requests.where((peer) => peer.id != id).toList();
    return true;
  }
}

class _RecoveringHost extends _RunningHost {
  _RecoveringHost() {
    running = false;
  }

  @override
  int? recoveryAttempt = 2;

  @override
  String? lastError;

  void failRecovery() {
    recoveryAttempt = null;
    lastError = '无法监听 TCP 47989';
    notifyListeners();
  }

  @override
  Future<void> start() {
    lastError = null;
    return super.start();
  }

  @override
  Future<void> stop() {
    recoveryAttempt = null;
    return super.stop();
  }
}

class _UpdatedMacHost extends _RunningHost {
  _UpdatedMacHost() {
    running = false;
  }

  String startupLog = 'Error: No screen capture permission!\n'
      'Fatal: Video failed to find working encoder';

  @override
  Future<void> start() async {
    final message = HostRuntime.captureFailure(startupLog);
    if (message != null) throw StateError(message);
    await super.start();
  }
}

void main() {
  testWidgets('an updated Mac can repair screen recording and retry hosting', (tester) async {
    final host = _UpdatedMacHost();
    addTearDown(host.dispose);
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger = tester.binding.defaultBinaryMessenger;
    String? opened;
    messenger.setMockMethodCallHandler(channel, (call) async {
      opened = call.arguments['url'] as String;
      return false;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(MaterialApp(home: HostPage(runtime: host)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开启被控'));
    await tester.pumpAndSettle();
    expect(find.textContaining('添加当前的 sm_remote.app'), findsOneWidget);
    expect(opened, isNull);
    await tester.tap(find.text('打开录屏设置'));
    await tester.pumpAndSettle();
    expect(opened, 'x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture');
    expect(find.textContaining('请手动打开'), findsOneWidget);
    host.startupLog = 'Info: Found encoder';
    await tester.tap(find.text('开启被控'));
    await tester.pumpAndSettle();
    expect(find.text('运行中'), findsOneWidget);
    expect(find.text('打开录屏设置'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  test('encoder failure alone does not tell the user to remove a recording grant', () {
    expect(HostRuntime.captureFailure('Video failed to find working encoder'), contains('图形驱动'));
    expect(HostRuntime.captureFailure('Info: CLIENT CONNECTED'), isNull);
  });

  testWidgets('port preview only lists ports for a valid base port', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: HostSettingsPage(
          initial: HostSettings(privacyScreen: true),
          running: false,
        ),
      ),
    );
    final port = find.widgetWithText(TextFormField, '服务基础端口（默认 47989）');
    for (final value in ['', '80', '65535']) {
      await tester.enterText(port, value);
      await tester.pumpAndSettle();
      expect(find.textContaining('之间的端口号'), findsOneWidget);
      expect(find.text('实际占用端口'), findsNothing);
    }
    await tester.enterText(port, '48989');
    await tester.pumpAndSettle();
    expect(find.text('HTTP 48989'), findsOneWidget);
    expect(find.text('会话工具 TCP 48991'), findsOneWidget);
  });
  testWidgets('a recovering host can be stopped without launching a second host', (
    tester,
  ) async {
    final host = _RecoveringHost();
    addTearDown(host.dispose);
    await tester.binding.setSurfaceSize(const Size(360, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: HostPage(runtime: host)));
    await tester.pumpAndSettle();
    expect(find.text('自动恢复中'), findsOneWidget);
    expect(find.textContaining('2/${host.recoveryLimit}'), findsOneWidget);
    expect(find.text('开启被控'), findsNothing);
    await tester.tap(find.text('停止被控'));
    await tester.pumpAndSettle();
    expect(find.text('已关闭'), findsOneWidget);
    expect(find.text('开启被控'), findsOneWidget);
    expect(host.running, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('recovery failure keeps the port fix and allows manual restart', (
    tester,
  ) async {
    final host = _RecoveringHost();
    addTearDown(host.dispose);
    await tester.pumpWidget(MaterialApp(home: HostPage(runtime: host)));
    await tester.pumpAndSettle();
    expect(find.text('输入配对码'), findsNothing);
    host.failRecovery();
    await tester.pumpAndSettle();
    expect(find.textContaining('无法监听 TCP 47989'), findsOneWidget);
    expect(find.text('去修改被控端口'), findsOneWidget);
    await tester.tap(find.text('开启被控'));
    await tester.pumpAndSettle();
    expect(find.text('运行中'), findsOneWidget);
    expect(find.text('去修改被控端口'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a previously saved name takes effect on explicit restart', (
    tester,
  ) async {
    final host = _RunningHost();
    addTearDown(host.dispose);
    await tester.pumpWidget(MaterialApp(home: HostPage(runtime: host)));
    await tester.pumpAndSettle();
    expect(find.text('会议室'), findsOneWidget);
    await tester.tap(find.byTooltip('修改被控端名称'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存并重启被控'));
    await tester.pumpAndSettle();
    expect(find.text(HostSettings.defaultName), findsOneWidget);
    expect(find.text('运行中'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an earlier poll cannot restore an ignored request', (
    tester,
  ) async {
    final host = _RunningHost();
    addTearDown(host.dispose);
    await tester.binding.setSurfaceSize(const Size(900, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: HostPage(runtime: host)));
    await tester.pumpAndSettle();
    final oldRequests = host.requests;
    final delayed = Completer<List<HostPeer>>();
    host.delayedPoll = delayed.future;
    await tester.tap(find.byTooltip('刷新配对状态'));
    await tester.pump();
    host.delayedPoll = null;
    await tester.tap(find.text('忽略'));
    await tester.pumpAndSettle();
    expect(find.text('平板'), findsNothing);
    delayed.complete(oldRequests);
    await tester.pumpAndSettle();
    expect(find.text('平板'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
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
    final hostname = Platform.localHostname.replaceAll(
      RegExp(r'[^a-zA-Z0-9_.-]'),
      '-',
    );
    expect(reset.displayName, hostname);
    expect(
      reset.sunshineOptions().split('\n'),
      contains('sunshine_name = $hostname'),
    );
    expect(reset.port, 48989);
    expect(reset.autoStartHost, isTrue);
  });

  test('session tools require explicit opt-in and survive unrelated edits', () {
    final invalid = HostSettings.fromJson({'privacyScreen': 1, 'clipboardSync': 'true'});
    expect(invalid.privacyScreen, isFalse);
    expect(invalid.clipboardSync, isFalse);
    final renamed = HostSettings.fromJson({
      'privacyScreen': true,
      'clipboardSync': true,
    }).copyWith(name: '工作站');
    expect(renamed.privacyScreen, isTrue);
    expect(renamed.clipboardSync, isTrue);
    expect(renamed.copyWith(privacyScreen: false).clipboardSync, isTrue);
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
