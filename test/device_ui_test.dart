import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sm_remote/device.dart';
import 'package:sm_remote/device_ui.dart';

class _LocalDevice extends Device {
  const _LocalDevice()
    : super(
        name: '测试电脑',
        host: 'studio.local',
        os: DeviceOs.linux,
        quickApps: const [QuickApp(name: 'Terminal', label: '终端', icon: 'terminal')],
      );

  @override
  Future<DeviceProbeResult> probe({
    Duration timeout = const Duration(seconds: 3),
  }) async => const DeviceProbeResult(online: true, latencyMs: 3);

  @override
  Future<bool> isReachable() async => true;
}

void main() {
  testWidgets(
    'connection failure restores the action and stays on the selected host',
    (tester) async {
      final result = Completer<void>();
      int attempts = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: DeviceHome(
            devices: const [_LocalDevice()],
            onAdd: (_) async {},
            onRemove: (_) async {},
            onConnect: (_) {
              attempts++;
              return result.future;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('3ms'), findsOneWidget);
      await tester.tap(find.text('测试电脑'));
      await tester.pumpAndSettle();
      expect(find.text('快速启动'), findsOneWidget);
      expect(find.text('终端'), findsOneWidget);
      await tester.tap(find.text('进入桌面'));
      await tester.pump();
      expect(attempts, 1);
      expect(find.text('正在连接…'), findsOneWidget);
      result.completeError(Exception('主机拒绝连接'));
      await tester.pumpAndSettle();
      expect(find.textContaining('主机拒绝连接'), findsOneWidget);
      expect(find.text('进入桌面'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('editing device port passes previousKey and keeps detail selected', (
    tester,
  ) async {
    var current = const <Device>[_LocalDevice()];
    String? recordedPrevKey;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) => DeviceHome(
            devices: current,
            onAdd: (_) async {},
            onRemove: (_) async {},
            onConnect: (_) async {},
            onUpdate: (updated, {previousKey}) async {
              recordedPrevKey = previousKey;
              setState(() {
                current = [
                  for (final d in current)
                    d.targetKey == (previousKey ?? updated.targetKey)
                        ? updated
                        : d,
                ];
              });
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('测试电脑'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑设备'));
    await tester.pumpAndSettle();
    final portField = find.widgetWithText(TextFormField, '服务端口（默认 47989）');
    await tester.enterText(portField, '48989');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(recordedPrevKey, 'studio.local:47989');
    expect(current.single.port, 48989);
    await tester.drag(find.byType(ListView).last, const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.text('studio.local:48989'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('successful connect records lastConnectedAt and hides Android OS in edit dialog', (
    tester,
  ) async {
    var current = const <Device>[_LocalDevice()];
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) => DeviceHome(
            devices: current,
            onAdd: (_) async {},
            onRemove: (_) async {},
            onConnect: (_) async {},
            onUpdate: (updated, {previousKey}) async {
              setState(() {
                current = [
                  for (final d in current)
                    d.targetKey == (previousKey ?? updated.targetKey)
                        ? updated
                        : d,
                ];
              });
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('测试电脑'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('进入桌面'));
    await tester.pumpAndSettle();

    expect(current.single.lastConnectedAt, isNotNull);
    await tester.drag(find.byType(ListView).last, const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.text('上次连接'), findsOneWidget);

    await tester.tap(find.text('编辑设备'));
    await tester.pumpAndSettle();
    expect(find.text('Android'), findsNothing);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });
}
