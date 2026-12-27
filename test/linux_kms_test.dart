import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:sm_remote/host_runtime.dart';
import 'package:sm_remote/host_settings.dart';
import 'package:sm_remote/host_settings_ui.dart';
import 'package:sm_remote/linux_kms.dart';

void main() {
  const path = '/opt/sm-remote-kms/1000';
  final ready = LinuxKms.fromStatus(0, '$path\n');

  test('only a matching authorized runtime can be used for KMS', () {
    expect(ready.forCapture('kms')?.path, path);
    expect(ready.forCapture('')?.path, path);
    for (final capture in ['portal', 'kwin', 'x11', 'wlr', 'nvfbc']) {
      expect(ready.forCapture(capture), isNull);
    }
    for (final result in [
      LinuxKms.fromStatus(0, '/tmp/untrusted'),
      LinuxKms.fromStatus(0, '$path/../1001'),
      LinuxKms.fromStatus(10, ''),
      LinuxKms.fromStatus(11, path),
      LinuxKms.fromStatus(12, path),
      LinuxKms.fromStatus(1, ''),
    ]) {
      expect(result.forCapture(''), isNull);
      expect(() => result.forCapture('kms'), throwsStateError);
    }
  });

  test('a failed KMS probe is harmless during automatic capture', () {
    const probe = 'Failed to gain CAP_SYS_ADMIN\n';
    const failure =
        '${probe}Unable to initialize capture method\n'
        'Video failed to find working encoder';
    expect(
      HostRuntime.captureFailure('${probe}Screencasting with XDG portal'),
      isNull,
    );
    expect(
      HostRuntime.captureFailure('Screencasting with KMS', kms: true),
      isNull,
    );
    expect(HostRuntime.captureFailure(failure, kms: true), contains('DRM'));
    expect(HostRuntime.captureFailure(failure), isNot(contains('KMS')));
  });

  group('Linux host settings', () {
    setUpAll(() {
      final previous = SharedPreferencesAsyncPlatform.instance;
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
    });

    Future<void> showPage(
      WidgetTester tester,
      HostSettings initial,
      Future<LinuxKms> Function(KmsAction) kms, {
      bool running = false,
      Size size = const Size(1100, 820),
    }) async {
      await initial.save();
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: HostSettingsPage(initial: initial, running: running, kms: kms),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> tap(WidgetTester tester, Finder finder) async {
      await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    bool canSave(WidgetTester tester) =>
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '保存设置'))
            .onPressed !=
        null;

    testWidgets(
      'cancel on a narrow screen keeps the previous capture and allows retry',
      (tester) async {
        var prompts = 0;
        await showPage(tester, const HostSettings(capture: 'portal'), (
          action,
        ) async {
          if (action == KmsAction.status) return LinuxKms.fromStatus(10, '');
          if (action == KmsAction.install && ++prompts == 1) {
            throw StateError(LinuxKms.authorizationError(126));
          }
          return ready;
        }, size: const Size(360, 740));
        await tap(tester, find.byKey(const ValueKey(('捕获方式', 'portal'))));
        await tap(tester, find.text(HostSettings.captureOptions['kms']!).last);
        expect(prompts, 0);
        expect(canSave(tester), isFalse);
        await tap(tester, find.text('安装并授权 KMS'));
        expect(find.textContaining('已取消 KMS'), findsOneWidget);
        expect((await HostSettings.load()).capture, 'portal');
        expect(canSave(tester), isFalse);
        await tap(tester, find.text('安装并授权 KMS'));
        expect(canSave(tester), isTrue);
        expect(find.textContaining('已取消 KMS'), findsNothing);
        await tap(tester, find.text('保存设置'));
        expect((await HostSettings.load()).capture, 'kms');
      },
    );

    testWidgets(
      'a stale install needs approval and removal preserves other settings',
      (tester) async {
        await showPage(
          tester,
          const HostSettings(capture: 'kms', port: 48989),
          (action) async => switch (action) {
            KmsAction.status => LinuxKms.fromStatus(11, ''),
            KmsAction.install => ready,
            KmsAction.remove => LinuxKms.fromStatus(10, ''),
          },
        );
        expect(canSave(tester), isFalse);
        await tap(tester, find.text('更新并授权 KMS'));
        expect(find.textContaining('当前账户已授权 KMS'), findsOneWidget);
        await tap(tester, find.text('撤销 KMS 授权'));
        await tap(tester, find.text('取消'));
        expect((await HostSettings.load()).capture, 'kms');
        await tap(tester, find.text('撤销 KMS 授权'));
        await tap(tester, find.text('撤销'));
        final settings = await HostSettings.load();
        expect(settings.capture, isEmpty);
        expect(settings.port, 48989);
      },
    );

    testWidgets('cannot change an existing grant under a running host', (
      tester,
    ) async {
      await showPage(
        tester,
        const HostSettings(capture: 'kms'),
        (_) async => ready,
        running: true,
      );
      expect(find.text('撤销 KMS 授权'), findsNothing);
      expect(find.textContaining('请先关闭被控'), findsOneWidget);
      expect(canSave(tester), isTrue);
    });
  }, skip: !Platform.isLinux);
}
