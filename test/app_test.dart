import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:sm_remote/device_ui.dart';
import 'package:sm_remote/main.dart';

void main() {
  setUp(() {
    final previous = SharedPreferencesAsyncPlatform.instance;
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  testWidgets('startup and resume reach devices without checking for updates', (
    tester,
  ) async {
    PackageInfo.setMockInitialValues(
      appName: 'sm_remote',
      packageName: 'dev.smremote.sm_remote',
      version: '0.4.9',
      buildNumber: '13',
      buildSignature: '',
    );
    final requests = <Uri>[];
    await http.runWithClient(
      () async {
        await tester.pumpWidget(const MainApp());
        await tester.pump();
        expect(find.text('添加设备'), findsOneWidget);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('使用帮助'));
        await tester.pumpAndSettle();
        expect(find.text('检查更新'), findsOneWidget);
        expect(requests, isEmpty);
        await tester.tap(find.text('检查更新'));
        await tester.pumpAndSettle();
      },
      () => MockClient((request) async {
        requests.add(request.url);
        throw http.ClientException('offline');
      }),
    );
    expect(requests.single.host, 'api.github.com');
    expect(find.textContaining('检查更新失败'), findsOneWidget);
  });

  testWidgets(
    'appearance follows the system until overridden and survives restart',
    (tester) async {
      final platform = tester.platformDispatcher;
      addTearDown(platform.clearPlatformBrightnessTestValue);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      Brightness brightness() =>
          Theme.of(tester.element(find.byType(DeviceHome))).brightness;
      Future<void> choose(String label) async {
        await tester.tap(find.byTooltip('设置'));
        await tester.pumpAndSettle();
        final option = find.ancestor(
          of: find.text(label),
          matching: find.byWidgetPredicate((w) => w is CheckedPopupMenuItem),
        );
        await tester.tap(option);
        await tester.pumpAndSettle();
      }

      await tester.binding.setSurfaceSize(const Size(320, 568));
      platform.platformBrightnessTestValue = Brightness.dark;
      await tester.pumpWidget(const MainApp());
      await tester.pumpAndSettle();
      expect(brightness(), Brightness.dark);
      platform.platformBrightnessTestValue = Brightness.light;
      await tester.pumpAndSettle();
      expect(brightness(), Brightness.light);
      await choose('暗色模式');
      expect(brightness(), Brightness.dark);
      await tester.pumpWidget(const SizedBox());
      await tester.binding.setSurfaceSize(const Size(980, 680));
      await tester.pumpWidget(const MainApp());
      await tester.pumpAndSettle();
      expect(brightness(), Brightness.dark);
      await choose('浅色模式');
      platform.platformBrightnessTestValue = Brightness.dark;
      await tester.pumpAndSettle();
      expect(brightness(), Brightness.light);
      await choose('跟随系统');
      expect(brightness(), Brightness.dark);
    },
  );
}
