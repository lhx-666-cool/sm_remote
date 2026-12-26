import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sm_remote/app_update.dart';
import 'package:sm_remote/device_ui.dart';
import 'package:sm_remote/update_ui.dart';

http.Response release(String tag) => http.Response(
  jsonEncode({'tag_name': tag, 'draft': false, 'prerelease': false}),
  200,
);

void main() {
  setUp(() {
    PackageInfo.setMockInitialValues(
      appName: 'sm_remote',
      packageName: 'dev.smremote.sm_remote',
      version: '0.4.9',
      buildNumber: '13',
      buildSignature: '',
    );
  });

  test(
    'compares numeric release components and ignores the build number',
    () async {
      for (final tag in ['v0.4.8', 'v0.4.9', 'v0.4.10', 'v0.10.0']) {
        final update = await http.runWithClient(
          () => AppUpdate.check(),
          () => MockClient((_) async => release(tag)),
        );
        expect(
          update.available,
          ['v0.4.10', 'v0.10.0'].contains(tag),
          reason: tag,
        );
      }
    },
  );

  testWidgets('closing a stalled manual check ignores its late result', (
    tester,
  ) async {
    final pending = Completer<http.Response>();
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final dialog = showUpdateDialog(tester.element(find.byType(Scaffold)));
    await http.runWithClient(
      () => tester.pumpAndSettle(),
      () => MockClient((_) => pending.future),
    );
    expect(find.text('正在检查更新…'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    await dialog;
    pending.complete(release('v1.0.0'));
    await tester.pumpAndSettle();
    expect(find.text('前往 GitHub'), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('Help offers a download for a newer release', (tester) async {
    final home = DeviceHome(
      devices: const [],
      onAdd: (_) async {},
      onRemove: (_) async {},
      onConnect: (
        _, {
        required appName,
        required viewOnly,
        required onStreamingChanged,
      }) async {},
    );
    await tester.pumpWidget(MaterialApp(home: home));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('使用帮助'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('检查更新'));
    await http.runWithClient(
      () => tester.pumpAndSettle(),
      () => MockClient((_) async => release('v0.4.10')),
    );
    expect(find.text('发现新版本 v0.4.10\n当前版本 v0.4.9'), findsOneWidget);
    expect(find.text('前往 GitHub'), findsOneWidget);
  });

  testWidgets('manual check shows when the app is up to date', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    unawaited(showUpdateDialog(tester.element(find.byType(Scaffold))));
    await http.runWithClient(
      () => tester.pumpAndSettle(),
      () => MockClient((_) async => release('v0.4.9')),
    );
    expect(find.text('当前版本 v0.4.9，已是最新版本。'), findsOneWidget);
    expect(find.text('前往 GitHub'), findsNothing);
  });

  testWidgets('manual check offers GitHub if the API is rate limited', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    unawaited(showUpdateDialog(tester.element(find.byType(Scaffold))));
    await http.runWithClient(
      () => tester.pumpAndSettle(),
      () => MockClient((_) async => http.Response('{}', 403)),
    );
    expect(find.textContaining('检查更新失败'), findsOneWidget);
    expect(find.text('前往 GitHub'), findsOneWidget);
  });
}
