import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sm_remote/app_update.dart';
import 'package:sm_remote/update_download.dart';
import 'package:sm_remote/update_ui.dart';

const _apk = 'app-arm64-v8a-release.apk';
const _prefix =
    'https://github.com/lhx-666-cool/sm_remote/releases/download/v1.2.0';
const _bytes = [10, 20, 30, 40, 50];

http.Response _release({
  String name = _apk,
  Map<String, Object?> overrides = const {},
}) => http.Response(
  jsonEncode({
    'tag_name': 'v1.2.0',
    'prerelease': false,
    'draft': false,
    'assets': [
      {
        'name': name,
        'state': 'uploaded',
        'size': _bytes.length,
        'digest': 'sha256:${sha256.convert(_bytes)}',
        'browser_download_url': '$_prefix/$name',
        ...overrides,
      },
    ],
  }),
  200,
);

Future<AppUpdate> _check(http.Response response) => http.runWithClient(
  () => AppUpdate.check(abi: Abi.androidArm64),
  () => MockClient((_) async => response),
);

Future<UpdateDownload> _download() async =>
    UpdateDownload((await _check(_release())).asset!);

// Disk I/O and the SHA-256 isolate run outside the widget test's fake clock.
Future<void> _downloadAndInstall(
  WidgetTester tester,
  http.Client Function() client,
) async {
  await tester.runAsync(
    () => http.runWithClient(() => tester.tap(find.text('下载并安装')), client),
  );
  await tester.pump();
  final elapsed = Stopwatch()..start();
  while (find.byType(LinearProgressIndicator).evaluate().isNotEmpty) {
    if (elapsed.elapsed > const Duration(seconds: 5)) {
      fail('Download did not complete');
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    PackageInfo.setMockInitialValues(
      appName: 'sm_remote',
      packageName: 'dev.smremote.sm_remote',
      version: '1.1.9',
      buildNumber: '1031',
      buildSignature: '',
    );
  });

  test('matches every published architecture and keeps Linux packaging', () {
    const names = {
      Abi.androidArm64: _apk,
      Abi.androidArm: 'app-armeabi-v7a-release.apk',
      Abi.androidX64: 'app-x86_64-release.apk',
      Abi.linuxX64: 'sm_remote-linux-x64.tar.gz',
      Abi.linuxArm64: 'sm_remote-linux-arm64.tar.gz',
      Abi.windowsX64: 'sm_remote-windows-x64.zip',
      Abi.macosArm64: 'sm_remote-macos-arm64.dmg',
    };
    for (final MapEntry(:key, :value) in names.entries) {
      expect(updateAssetName(key, appImage: false), value);
    }
    expect(
      updateAssetName(Abi.linuxX64, appImage: true),
      'sm_remote-linux-x64.AppImage',
    );
    expect(
      updateAssetName(Abi.linuxArm64, appImage: true),
      'sm_remote-linux-arm64.AppImage',
    );
    expect(updateAssetName(Abi.macosX64, appImage: false), isNull);
    expect(updateAssetName(Abi.windowsArm64, appImage: false), isNull);
    expect(updateAssetName(Abi.androidIA32, appImage: false), isNull);
  });

  test(
    'keeps a newer version visible but rejects unusable or unrelated assets',
    () async {
      for (final response in [
        _release(name: 'app-x86_64-release.apk'),
        _release(overrides: {'size': 0}),
        _release(overrides: {'digest': null}),
        _release(overrides: {'digest': 'sha256:bad'}),
        _release(overrides: {'state': 'open'}),
        _release(
          overrides: {'browser_download_url': 'https://example.org/$_apk'},
        ),
        _release(overrides: {'browser_download_url': '$_prefix/$_apk?other=1'}),
      ]) {
        final update = await _check(response);
        expect(update.available, isTrue);
        expect(update.asset, isNull);
      }
    },
  );

  test('follows GitHub asset redirects, verifies bytes and removes the private copy', () async {
    final job = await _download();
    addTearDown(job.discard);
    final progress = <int>[];
    final file = await http.runWithClient(
      () => job.run(progress.add),
      () => MockClient.streaming((request, _) async {
        if (request.url.host == 'github.com') {
          expect(request.url.toString(), '$_prefix/$_apk');
          return http.StreamedResponse(
            const Stream.empty(),
            302,
            headers: {
              'location': 'https://release-assets.githubusercontent.com/asset',
            },
          );
        }
        expect(request.url.host, 'release-assets.githubusercontent.com');
        return http.StreamedResponse(
          Stream.fromIterable([_bytes.take(2).toList(), _bytes.sublist(2)]),
          200,
        );
      }),
    );
    expect(progress, [2, 5]);
    expect(await file.readAsBytes(), _bytes);
    await job.discard();
    expect(await file.parent.exists(), isFalse);
  });

  test(
    'rejects bad redirects, truncation, extra bytes and a wrong SHA-256',
    () async {
      for (final response in [
        http.StreamedResponse(
          const Stream.empty(),
          302,
          headers: {'location': 'http://github.com/file'},
        ),
        http.StreamedResponse(
          const Stream.empty(),
          302,
          headers: {'location': 'https://badgithubusercontent.com/file'},
        ),
        http.StreamedResponse(Stream.value(_bytes), 200, contentLength: 99),
        http.StreamedResponse(Stream.value([1, 2]), 200),
        http.StreamedResponse(Stream.value([..._bytes, 6]), 200),
        http.StreamedResponse(Stream.value([1, 2, 3, 4, 5]), 200),
      ]) {
        final job = await _download();
        await expectLater(
          http.runWithClient(
            () => job.run((_) {}),
            () => MockClient.streaming((_, _) async => response),
          ),
          throwsFormatException,
        );
        expect(job.file, isNull);
      }
    },
  );

  test(
    'cancellation at the end of the stream prevents installer handoff',
    () async {
      final job = await _download();
      await expectLater(
        http.runWithClient(
          () => job.run((_) => job.cancel()),
          () => MockClient((_) async => http.Response.bytes(_bytes, 200)),
        ),
        throwsA(isA<http.RequestAbortedException>()),
      );
      expect(job.file, isNull);
    },
  );

  testWidgets(
    'invalid bytes cannot trigger desktop restart and a verified retry can',
    (tester) async {
      const name = 'sm_remote-windows-x64.zip';
      UpdateDownload? handoff;
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      unawaited(
        showUpdateDialog(
          tester.element(find.byType(Scaffold)),
          abi: Abi.windowsX64,
          installDesktop: (task) async {
            handoff = task;
          },
        ),
      );
      await http.runWithClient(
        () => tester.pumpAndSettle(),
        () => MockClient((_) async => _release(name: name)),
      );
      expect(find.textContaining('断开本机被控连接'), findsOneWidget);
      expect(find.text('使用 Shizuku 安装'), findsNothing);
      Future<void> attempt(List<int> bytes) => _downloadAndInstall(
        tester,
        () => MockClient((_) async => http.Response.bytes(bytes, 200)),
      );
      await attempt([1, 2, 3, 4, 5]);
      expect(handoff, isNull);
      expect(find.textContaining('SHA-256 校验失败'), findsOneWidget);
      await attempt(_bytes);
      expect(await tester.runAsync(() => handoff!.file!.readAsBytes()), _bytes);
      await tester.runAsync(handoff!.discard);
    },
  );

  testWidgets(
    'system permission refusal keeps the APK for an explicit Shizuku retry',
    (tester) async {
      const channel = MethodChannel('dev.smremote/update');
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.arguments['shizuku'] == false) {
          throw PlatformException(code: 'install_denied', message: '未允许安装未知应用');
        }
        return 'installed';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      unawaited(
        showUpdateDialog(
          tester.element(find.byType(Scaffold)),
          abi: Abi.androidArm64,
        ),
      );
      await http.runWithClient(
        () => tester.pumpAndSettle(),
        () => MockClient((_) async => _release()),
      );
      await _downloadAndInstall(
        tester,
        () => MockClient((_) async => http.Response.bytes(_bytes, 200)),
      );
      expect(calls.single.arguments['shizuku'], isFalse);
      expect(find.textContaining('未允许安装未知应用'), findsOneWidget);
      await tester.tap(find.text('使用 Shizuku 安装'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('安装已下载的更新'));
      await tester.pumpAndSettle();
      expect(calls.last.arguments['shizuku'], isTrue);
      expect(calls.last.arguments['path'], calls.first.arguments['path']);
      expect(find.textContaining('安装完成'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'Shizuku refusal permits explicit system install of the same verified file',
    (tester) async {
      const channel = MethodChannel('dev.smremote/update');
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.arguments['shizuku'] == true) {
          throw PlatformException(code: 'shizuku_denied', message: '未获授权');
        }
        return 'submitted';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      unawaited(
        showUpdateDialog(
          tester.element(find.byType(Scaffold)),
          abi: Abi.androidArm64,
        ),
      );
      await http.runWithClient(
        () => tester.pumpAndSettle(),
        () => MockClient((_) async => _release()),
      );
      expect(calls, isEmpty);
      await tester.tap(find.text('使用 Shizuku 安装'));
      await tester.pumpAndSettle();
      var downloads = 0;
      await _downloadAndInstall(
        tester,
        () => MockClient((_) async {
          downloads++;
          return http.Response.bytes(_bytes, 200);
        }),
      );
      expect(find.textContaining('未获授权'), findsOneWidget);
      expect(calls.single.arguments['shizuku'], isTrue);
      expect(calls.single.arguments['version'], '1.2.0');
      expect(
        calls.single.arguments['sha256'],
        sha256.convert(_bytes).toString(),
      );
      final path = calls.single.arguments['path'] as String;
      expect(await tester.runAsync(() => File(path).readAsBytes()), _bytes);
      await tester.tap(find.text('安装已下载的更新'));
      await tester.pumpAndSettle();
      expect(downloads, 1);
      expect(calls.last.arguments['shizuku'], isFalse);
      expect(calls.last.arguments['path'], path);
      expect(find.textContaining('已打开系统安装器'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
    },
  );
}
