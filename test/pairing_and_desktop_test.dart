import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sm_remote/autostart.dart';
import 'package:sm_remote/desktop_lifecycle.dart';
import 'package:sm_remote/desktop_session.dart';
import 'package:sm_remote/discovery.dart';
import 'package:sm_remote/host_runtime.dart';
import 'package:sm_remote/host_ui.dart';

class _PairingHost extends HostRuntime {
  String? approvedName;

  @override
  bool get running => true;

  @override
  Future<List<HostPeer>> pending() async => [
    if (approvedName == null) const HostPeer(id: 'request', name: '平板'),
  ];

  @override
  Future<List<HostPeer>> clients() async => [];

  @override
  Future<void> approve(String id, String pin, String name) async {
    approvedName = name;
  }
}

void main() {
  test('pairing names use the UTF-8 byte limit after trimming', () {
    expect(HostPeer.validateName('   '), isNotNull);
    expect(HostPeer.validateName('x' * 128), isNull);
    expect(HostPeer.validateName('x' * 129), isNotNull);
    expect(HostPeer.validateName('  ${'机' * 42}AB  '), isNull);
    expect(HostPeer.validateName('机' * 43), isNotNull);
  });

  testWidgets('pairing keeps the PIN when correcting an oversized name', (
    tester,
  ) async {
    final host = _PairingHost();
    await tester.binding.setSurfaceSize(const Size(900, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: HostPage(runtime: host)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('输入配对码'));
    await tester.tap(find.text('输入配对码'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '1234');
    await tester.enterText(find.byType(TextField).first, '机' * 43);
    await tester.pumpAndSettle();
    expect(find.text('设备名称不能超过 128 字节'), findsOneWidget);
    final confirm = find.widgetWithText(FilledButton, '确认配对');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.enterText(find.byType(TextField).first, '  ${'a' * 128}  ');
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(host.approvedName, 'a' * 128);
    await tester.pumpWidget(const SizedBox());
    host.dispose();
  });

  test('deduplicatePendingPairings keeps newest request per client and marks older duplicates stale', () {
    const oldReq = HostPeer(
      id: '00000000000000000000000000000001',
      name: 'Workstation',
      address: '192.168.1.20',
    );
    const otherClient = HostPeer(
      id: '00000000000000000000000000000002',
      name: 'Pixel 9',
      address: '192.168.1.30',
    );
    const retryReq = HostPeer(
      id: '00000000000000000000000000000003',
      name: 'Workstation',
      address: '192.168.1.20',
    );
    const sameNameDifferentIp = HostPeer(
      id: '00000000000000000000000000000004',
      name: 'Workstation',
      address: '192.168.1.40',
    );

    final split = HostRuntime.deduplicatePendingPairings([
      oldReq,
      otherClient,
      retryReq,
      sameNameDifferentIp,
    ]);

    expect(split.stale.map((e) => e.id), [oldReq.id]);
    expect(split.active.map((e) => e.id), [
      sameNameDifferentIp.id,
      retryReq.id,
      otherClient.id,
    ]);
  });

  test(
    'cancelling a PIN ignores late success and never starts a stream',
    () async {
      final dir = await Directory.systemTemp.createTemp('sm_remote_pair_');
      addTearDown(() => dir.delete(recursive: true));
      final helper = File('${dir.path}/helper');
      await helper.writeAsString(r'''#!/bin/sh
printf '%s\n' "$1" >> commands
printf 'PIN 1234\nOK\n'
''');
      final chmod = await Process.run('chmod', ['+x', helper.path]);
      expect(chmod.exitCode, 0, reason: '${chmod.stderr}');
      final events = <String>[];
      await IOOverrides.runZoned(
        () => connectDesktop(
          'desktop.invalid',
          (pin) async {
            events.add(pin);
            cancelDesktopPairing();
          },
          hidePin: () => events.add('hidden'),
          onStreamingChanged: (active) => events.add('streaming: $active'),
          width: 1920,
          height: 1080,
          fps: 60,
          bitrate: 8000,
          playHostAudio: false,
          absoluteMouse: true,
        ),
        createFile: (_) => helper,
      );
      expect(events, ['1234', 'hidden']);
      expect(await File('${dir.path}/commands').readAsLines(), ['pair']);
    },
    skip: Platform.isWindows,
  );

  test(
    'Linux autostart reads the active command and disable flags only',
    () async {
      final dir = await Directory.systemTemp.createTemp('sm_remote_autostart_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/sm-remote.desktop');
      await IOOverrides.runZoned(() async {
        await AutoStart.setEnabled(true);
        final entry = await file.readAsString();
        await file.writeAsString(entry.replaceFirst('Exec=', '#Exec='));
        expect(await AutoStart.isEnabled(), isFalse);
        await file.writeAsString('${entry}Hidden = true\n');
        expect(await AutoStart.isEnabled(), isFalse);
        await file.writeAsString('$entry[Desktop Action Other]\nHidden=true\n');
        expect(await AutoStart.isEnabled(), isTrue);
      }, createFile: (_) => file);
    },
    skip: !Platform.isLinux,
  );

  test('DesktopStreamConfig merges valid toolbar reconnect settings and rejects invalid values', () {
    const initial = DesktopStreamConfig(
      width: 1920,
      height: 1080,
      fps: 60,
      bitrate: 8000,
      playHostAudio: false,
      absoluteMouse: true,
      viewOnly: false,
      displayMode: 'windowed',
      videoDecoder: 'auto',
      diagnostics: false,
    );

    final updated = initial.mergeReconnect({
      'width': 2560,
      'height': 1440,
      'fps': 120,
      'bitrate': 30000,
      'playHostAudio': true,
      'absoluteMouse': false,
      'viewOnly': true,
      'displayMode': 'borderless',
      'videoDecoder': 'hardware',
      'diagnostics': true,
    });

    expect(updated.width, 2560);
    expect(updated.height, 1440);
    expect(updated.fps, 120);
    expect(updated.bitrate, 30000);
    expect(updated.playHostAudio, isTrue);
    expect(updated.absoluteMouse, isFalse);
    expect(updated.viewOnly, isTrue);
    expect(updated.displayMode, 'borderless');
    expect(updated.videoDecoder, 'hardware');
    expect(updated.diagnostics, isTrue);

    final args = updated.toStreamArguments(
      '192.168.1.50',
      'Desktop',
      softwareOnlyOverride: false,
    );
    expect(args, containsAllInOrder(['--display-mode', 'borderless']));
    expect(args, contains('--view-only'));
    expect(args, containsAllInOrder(['--resolution', '2560x1440']));
    expect(args, containsAllInOrder(['--fps', '120']));
    expect(args, containsAllInOrder(['--bitrate', '30000']));
    expect(args, contains('--audio-on-host'));
    expect(args, contains('--no-absolute-mouse'));
    expect(args, contains('--performance-overlay'));
    expect(args, containsAllInOrder(['--video-decoder', 'hardware']));

    // Out-of-range / invalid values fall back to existing config.
    final sanitized = updated.mergeReconnect({
      'width': 10,
      'height': 99999,
      'fps': 1000,
      'bitrate': 50,
      'displayMode': 'invalid',
      'videoDecoder': 'unknown',
    });
    expect(sanitized.width, 2560);
    expect(sanitized.height, 1440);
    expect(sanitized.fps, 120);
    expect(sanitized.bitrate, 30000);
    expect(sanitized.displayMode, 'borderless');
    expect(sanitized.videoDecoder, 'hardware');
  });

  test('HostRuntime.readTailText reads tail safely with malformed UTF-8', () async {
    final dir = await Directory.systemTemp.createTemp('sm_remote_tail_test');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/sunshine.log');
    final bytes = <int>[
      ...List<int>.filled(200, 0x41), // 'A' * 200
      0xFF, 0xFE, // invalid UTF-8 bytes
      ...'tail-ok'.codeUnits,
    ];
    await file.writeAsBytes(bytes);

    final tail = await HostRuntime.readTailText(file, maxChars: 12);
    expect(tail.endsWith('tail-ok'), isTrue);
    expect(tail.length, 12);
  });

  test('LanDiscovery.parseMdnsSrvPorts rejects reserved DNS label flags', () {
    // Minimal 12-byte mDNS header with 1 answer, followed by a name starting with 0x40 (reserved label type).
    final badPacket = Uint8List.fromList([
      0x00, 0x00, 0x84, 0x00,
      0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00,
      0x40, 0x01, 0x61, 0x00, // reserved 0x40 label
      0x00, 0x21, 0x00, 0x01, // SRV IN
      0x00, 0x00, 0x00, 0x78, // TTL
      0x00, 0x08, // RDLENGTH
      0x00, 0x00, 0x00, 0x00, 0xBB, 0x75, 0x00, 0x00,
    ]);
    expect(LanDiscovery.parseMdnsSrvPorts(badPacket), isEmpty);
  });

  testWidgets('macOS close request hides to background and exit terminates cleanly', (
    tester,
  ) async {
    final calls = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(DesktopLifecycle.macChannel, (call) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(DesktopLifecycle.macChannel, null),
    );

    final host = _PairingHost();
    addTearDown(host.dispose);
    late BuildContext capturedContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            capturedContext = context;
            return const Scaffold(body: SizedBox());
          },
        ),
      ),
    );

    final lifecycle = DesktopLifecycle(
      host,
      () => capturedContext,
      isMacOS: true,
      setupTray: () => true,
    );
    addTearDown(lifecycle.dispose);
    await lifecycle.initialize();
    expect(calls, ['initialize']);

    // Simulate macOS native close button event -> user picks "后台运行".
    final closeMsg = const StandardMethodCodec().encodeMethodCall(
      const MethodCall('closeRequested'),
    );
    await messenger.handlePlatformMessage(
      DesktopLifecycle.macChannel.name,
      closeMsg,
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(find.text('关闭主界面？'), findsOneWidget);
    await tester.tap(find.text('后台运行'));
    await tester.pumpAndSettle();
    expect(calls, ['initialize', 'hideToBackground']);

    // Simulate second close request -> user picks "退出并停止被控".
    await messenger.handlePlatformMessage(
      DesktopLifecycle.macChannel.name,
      closeMsg,
      (_) {},
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('退出并停止被控'));
    await tester.pumpAndSettle();
    expect(calls, ['initialize', 'hideToBackground', 'terminate']);
  });
}
