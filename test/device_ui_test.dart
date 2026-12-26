import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sm_remote/device.dart';
import 'package:sm_remote/device_dialogs.dart';
import 'package:sm_remote/device_ui.dart';
import 'package:sm_remote/stream_settings.dart';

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
}

class _DelayedDevice extends Device {
  _DelayedDevice()
    : super(name: '旧名称', lastSeenHostname: '旧名称', host: 'pc.local');

  final firstProbe = Completer<DeviceProbeResult>();
  bool _started = false;

  @override
  Future<DeviceProbeResult> probe({
    Duration timeout = const Duration(seconds: 3),
  }) {
    if (_started) {
      return Future.value(const DeviceProbeResult(online: true, latencyMs: 7));
    }
    _started = true;
    return firstProbe.future;
  }
}

void main() {
  testWidgets(
    'resizing keeps the selected host and exposes back on compact screens',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(980, 680));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final other = _DelayedDevice();
      other.firstProbe.complete(DeviceProbeResult.offline);
      String? connected;
      await tester.pumpWidget(
        MaterialApp(
          home: DeviceHome(
            devices: [const _LocalDevice(), other],
            onAdd: (_) async {},
            onRemove: (_) async {},
            onHost: () {},
            onSettings: () {},
            onConnect: (
              device, {
              required appName,
              required viewOnly,
              required onStreamingChanged,
            }) async => connected = device.host,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('进入桌面'), findsOneWidget);
      expect(find.byTooltip('返回设备列表'), findsNothing);
      await tester.tap(find.text('旧名称'));
      await tester.pumpAndSettle();
      await tester.binding.setSurfaceSize(const Size(320, 568));
      await tester.pumpAndSettle();
      expect(find.text('测试电脑'), findsNothing);
      await tester.tap(find.text('进入桌面'));
      await tester.pumpAndSettle();
      expect(connected, 'pc.local');
      await tester.tap(find.byTooltip('返回设备列表'));
      await tester.pumpAndSettle();
      expect(find.text('测试电脑'), findsOneWidget);
      expect(find.text('进入桌面'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('manual address survives the keyboard shrinking the add dialog', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Device? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<Device>(
                context: context,
                builder: (_) => AddDeviceDialog(
                  exists: (_, _) => false,
                  onSave: (device) async => saved = device,
                  startScanImmediately: false,
                ),
              ),
              child: const Text('手动添加'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('手动添加'));
    await tester.pumpAndSettle();
    final address = find.widgetWithText(TextFormField, '主机地址');
    await tester.ensureVisible(address);
    await tester.enterText(address, 'studio.local');
    tester.view.viewInsets = FakeViewPadding(
      bottom: 320 * tester.view.devicePixelRatio,
    );
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    final port = find.widgetWithText(TextFormField, '端口');
    await tester.ensureVisible(port);
    await tester.enterText(port, '48989');
    await tester.pumpAndSettle();
    final add = find.text('添加设备');
    await tester.ensureVisible(add);
    await tester.pumpAndSettle();
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(saved?.displayAddress, 'studio.local:48989');
    expect(find.byType(AddDeviceDialog), findsNothing);
  });

  testWidgets('an invalid address is revealed above the keyboard and clears on correction', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 560));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.view.viewInsets = FakeViewPadding(
      bottom: 320 * tester.view.devicePixelRatio,
    );
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final dialog = showDialog<Device>(
      context: tester.element(find.byType(Scaffold)),
      builder: (_) => AddDeviceDialog(
        startScanImmediately: false,
        exists: (host, port) => host == 'pc.local' && port == Device.defaultPort,
        onSave: (_) async {},
      ),
    );
    await tester.pumpAndSettle();
    final address = find.widgetWithText(TextFormField, '主机地址');
    await tester.ensureVisible(address);
    await tester.enterText(address, 'pc.local');
    await tester.pumpAndSettle();
    final add = find.text('添加设备');
    await tester.ensureVisible(add);
    await tester.pumpAndSettle();
    await tester.tap(add);
    await tester.pumpAndSettle();
    final error = find.text('此设备已在列表中');
    expect(tester.getTopLeft(error).dy, greaterThan(0));
    expect(tester.getBottomLeft(error).dy, lessThan(240));
    await tester.enterText(address, 'new.local');
    await tester.pumpAndSettle();
    expect(error, findsNothing);
    await tester.ensureVisible(add);
    await tester.pumpAndSettle();
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect((await dialog)?.host, 'new.local');
  });

  testWidgets('a pending global settings load blocks duplicate opens', (tester) async {
    await tester.binding.setSurfaceSize(const Size(980, 680));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final loading = Completer<void>();
    var opens = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: DeviceHome(
          devices: const [_LocalDevice()],
          onAdd: (_) async {},
          onRemove: (_) async {},
          onSettings: () {
            opens++;
            return loading.future;
          },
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
    Future<void> openSettings() async {
      await tester.tap(find.byTooltip('设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('默认串流设置'));
      await tester.pumpAndSettle();
    }

    await openSettings();
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    expect(find.text('默认串流设置'), findsNothing);
    expect(opens, 1);
    loading.complete();
    await tester.pumpAndSettle();
    await openSettings();
    expect(opens, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('desktop diagnostics and exact bitrate survive mode switches', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.linux),
        home: const Scaffold(),
      ),
    );
    StreamSettings? saved;
    Future<void> tap(String text) async {
      final item = find.text(text).last;
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    for (final usePreset in [false, true]) {
      unawaited(showDialog<bool>(
        context: tester.element(find.byType(Scaffold)),
        builder: (_) => StreamSettingsDialog(
          initial: const StreamSettings(bitrate: 12345),
          onSaveOverride: (settings) async => saved = settings,
        ),
      ));
      await tester.pumpAndSettle();
      final input = find.byType(TextFormField);
      await tester.ensureVisible(input);
      await tester.enterText(input, '18765');
      await tester.pumpAndSettle();
      await tap('自定义码率');
      await tap('超清  14 Mbps');
      await tap('超清  14 Mbps');
      await tap('自定义码率');
      expect(tester.widget<TextFormField>(input).controller!.text, '18765');
      if (usePreset) {
        await tap('自定义码率');
        await tap('超清  14 Mbps');
      }
      await tap('默认开启串流诊断浮窗');
      await tap('保存配置');
      expect(saved?.diagnostics, isTrue);
      expect(saved?.bitrate, usePreset ? 14000 : 18765);
    }
  });

  testWidgets('an offline result lasts until the next refresh', (tester) async {
    final device = _DelayedDevice();
    await tester.pumpWidget(
      MaterialApp(
        home: DeviceHome(
          devices: [device],
          onAdd: (_) async {},
          onRemove: (_) async {},
          onConnect: (
            _, {
            required appName,
            required viewOnly,
            required onStreamingChanged,
          }) async {},
        ),
      ),
    );
    device.firstProbe.complete(DeviceProbeResult.offline);
    await tester.pumpAndSettle();
    expect(find.text('离线设备 1'), findsOneWidget);
    await tester.tap(find.byTooltip('刷新设备状态'));
    await tester.pumpAndSettle();
    expect(find.text('在线设备 1'), findsOneWidget);
    expect(find.text('7ms'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'saving a local edit preserves details discovered while editing',
    (tester) async {
      final initial = _DelayedDevice();
      Device current = initial;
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
              onUpdate: (_, change) async {
                setState(() => current = change(current));
                return current;
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('旧名称'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑设备'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, '我的电脑');
      initial.firstProbe.complete(
        const DeviceProbeResult(
          online: true,
          hostname: 'DESKTOP-1234',
          macAddress: 'AA:BB:CC:DD:EE:FF',
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('我的电脑'), findsOneWidget);
      expect(current.hasCustomName, isTrue);
      expect(current.defaultName, 'DESKTOP-1234');
      expect(current.macAddress, 'AA:BB:CC:DD:EE:FF');
      expect(current.os, DeviceOs.windows);
      await tester.pumpWidget(const SizedBox());
    },
  );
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
      final device = _LocalDevice(
        name: name,
        lastSeenHostname: '旧名称',
        advertisedName: '新名称',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: DeviceHome(
            key: ValueKey(name),
            devices: [device],
            onAdd: (_) async {},
            onRemove: (_) async {},
            onConnect: (
              _, {
              required appName,
              required viewOnly,
              required onStreamingChanged,
            }) async {},
            onUpdate: (_, change) async => saved = change(device),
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
            onUpdate: (_, change) async {
              final updated = change(current);
              setState(() => current = Device.fromJson(updated.toJson()));
              return current;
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

    // Explicitly saving the current name pins it even before the host changes.
    await tester.tap(rename);
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(current.copyWith(lastSeenHostname: '新主机').name, '书房');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('long device names leave settings usable on narrow screens', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    StreamSettings? saved;
    var reset = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<bool>(
                context: context,
                builder: (_) => StreamSettingsDialog(
                  initial: const StreamSettings(),
                  deviceName: '远程电脑' * 40,
                  hasDeviceOverride: true,
                  onSaveOverride: (settings) async => saved = settings,
                  onResetToGlobal: () async => reset = true,
                ),
              ),
              child: const Text('设置'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('1920 × 1080'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('720p').last);
    await tester.pumpAndSettle();
    final audio = find.text('被控端静音运行');
    await tester.ensureVisible(audio);
    await tester.pumpAndSettle();
    await tester.tap(audio);
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存配置'));
    await tester.pumpAndSettle();
    expect(saved?.height, 720);
    expect(saved?.playHostAudio, isTrue);
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复跟随全局'));
    await tester.pumpAndSettle();
    expect(reset, isTrue);
    expect(find.byType(StreamSettingsDialog), findsNothing);
  });

  testWidgets('cancelling before streaming does not record a connection', (
    tester,
  ) async {
    Device current = const _LocalDevice();
    await tester.pumpWidget(
      MaterialApp(
        home: DeviceHome(
          devices: const [_LocalDevice()],
          onAdd: (_) async {},
          onRemove: (_) async {},
          onUpdate: (_, change) async => current = change(current),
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
    expect(current.lastConnectedAt, isNull);
    expect(find.text('进入桌面'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'editing device port updates the original target and keeps detail selected',
    (tester) async {
      var current = const <Device>[_LocalDevice()];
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
              onUpdate: (key, change) async {
                if (key != current.single.targetKey) return null;
                final updated = change(current.single);
                setState(() => current = [updated]);
                return updated;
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
              onUpdate: (key, change) async {
                if (key != current.single.targetKey) return null;
                final updated = change(current.single);
                setState(() => current = [updated]);
                return updated;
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
