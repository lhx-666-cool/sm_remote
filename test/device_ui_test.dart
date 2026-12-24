import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sm_remote/device.dart';
import 'package:sm_remote/device_ui.dart';

class _LocalDevice extends Device {
  const _LocalDevice({
    super.name = '测试电脑',
    super.lastSeenHostname,
    this.advertisedName,
    this.online = true,
  }) : super(
         host: 'studio.local',
         os: DeviceOs.linux,
         quickApps: const [
           QuickApp(name: 'Terminal', label: '终端', icon: 'terminal'),
         ],
       );

  final String? advertisedName;
  final bool online;

  @override
  Future<DeviceProbeResult> probe({
    Duration timeout = const Duration(seconds: 3),
  }) async =>
      DeviceProbeResult(online: online, latencyMs: 3, hostname: advertisedName);

  @override
  Future<bool> isReachable() async => online;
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
            onConnect:
                (
                  _, {
                  required appName,
                  required viewOnly,
                  required onStreamingChanged,
                }) {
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

  testWidgets('a host rename follows discovery but preserves a local alias', (
    tester,
  ) async {
    for (final (name, expected) in [('旧名称', '新名称'), ('我的备注', '我的备注')]) {
      Device? saved;
      await tester.pumpWidget(
        MaterialApp(
          home: DeviceHome(
            key: ValueKey(name),
            devices: [
              _LocalDevice(
                name: name,
                lastSeenHostname: '旧名称',
                advertisedName: '新名称',
              ),
            ],
            onAdd: (_) async {},
            onRemove: (_) async {},
            onConnect: (
              _, {
              required appName,
              required viewOnly,
              required onStreamingChanged,
            }) async {},
            onUpdate: (device, {previousKey}) async => saved = device,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(saved?.name, expected);
      expect(saved?.lastSeenHostname, '新名称');
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an offline device can be renamed and reset on the controller', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Device current = const _LocalDevice(
      name: '书房',
      lastSeenHostname: '书房',
      online: false,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) => DeviceHome(
            devices: [current],
            onAdd: (_) async {},
            onRemove: (_) async {},
            onConnect: (
              _, {
              required appName,
              required viewOnly,
              required onStreamingChanged,
            }) async {},
            onUpdate: (device, {previousKey}) async {
              setState(() => current = Device.fromJson(device.toJson()));
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('书房'));
    await tester.pumpAndSettle();
    final rename = find.byTooltip('修改被控端名称');
    await tester.tap(rename);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '  ');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('请输入显示名称'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '  备用电脑  ');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('备用电脑'), findsOneWidget);
    expect(current.targetKey, 'studio.local:47989');
    expect(current.quickApps.single.name, 'Terminal');
    await tester.tap(find.byTooltip('返回设备列表'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('备用电脑'));
    await tester.pumpAndSettle();
    await tester.tap(rename);
    await tester.pumpAndSettle();
    await tester.tap(find.text('跟随被控端名称'));
    await tester.pumpAndSettle();
    expect(find.text('书房'), findsOneWidget);
    expect(current.hasCustomName, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('cancelling before streaming does not record a connection', (
    tester,
  ) async {
    final updates = <Device>[];
    await tester.pumpWidget(
      MaterialApp(
        home: DeviceHome(
          devices: const [_LocalDevice()],
          onAdd: (_) async {},
          onRemove: (_) async {},
          onUpdate: (device, {previousKey}) async => updates.add(device),
          onConnect: (
            _, {
            required appName,
            required viewOnly,
            required onStreamingChanged,
          }) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('测试电脑'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('观看模式'));
    await tester.pumpAndSettle();
    expect(updates, isEmpty);
    expect(find.text('进入桌面'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'editing device port passes previousKey and keeps detail selected',
    (tester) async {
      var current = const <Device>[_LocalDevice()];
      String? recordedPrevKey;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) => DeviceHome(
              devices: current,
              onAdd: (_) async {},
              onRemove: (_) async {},
              onConnect: (
                _, {
                required appName,
                required viewOnly,
                required onStreamingChanged,
              }) async {},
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
    },
  );

  testWidgets(
    'live session records the first connection and resets after disconnect',
    (tester) async {
      var current = const <Device>[_LocalDevice()];
      final disconnected = Completer<void>();
      late ValueChanged<bool> streamingChanged;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) => DeviceHome(
              devices: current,
              onAdd: (_) async {},
              onRemove: (_) async {},
              onConnect:
                  (
                    _, {
                    required appName,
                    required viewOnly,
                    required onStreamingChanged,
                  }) {
                    streamingChanged = onStreamingChanged;
                    return disconnected.future;
                  },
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
      await tester.pump();
      expect(current.single.lastConnectedAt, isNull);
      streamingChanged(true);
      await tester.pumpAndSettle();
      expect(find.text('正在连接…'), findsNothing);
      expect(find.text('已连接'), findsOneWidget);
      final firstConnection = current.single.lastConnectedAt;
      expect(firstConnection, isNotNull);
      streamingChanged(false);
      await tester.pump();
      expect(find.text('正在连接…'), findsOneWidget);
      streamingChanged(true);
      await tester.pumpAndSettle();
      expect(find.text('已连接'), findsOneWidget);
      expect(current.single.lastConnectedAt, firstConnection);
      disconnected.complete();
      await tester.pumpAndSettle();
      expect(find.text('已连接'), findsNothing);
      expect(find.text('进入桌面'), findsOneWidget);
      await tester.drag(find.byType(ListView).last, const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(find.text('上次连接'), findsOneWidget);

      await tester.tap(find.text('编辑设备'));
      await tester.pumpAndSettle();
      expect(find.text('Android'), findsNothing);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    },
  );
}
