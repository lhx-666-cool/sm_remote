import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:sm_remote/device.dart';
import 'package:sm_remote/discovery.dart';
import 'package:sm_remote/stream_config.dart';
import 'package:sm_remote/wol.dart';

void main() {
  test('manual input accepts host names and bracketed IPv6', () {
    expect(Device.normalizeHost(' Studio-PC.local. '), 'studio-pc.local');
    expect(Device.normalizeHost('[::1]'), '::1');
    expect(Device.normalizeHost('192.168.1.20'), '192.168.1.20');
  });

  test('IPv6 addresses with non-default ports copy as a single endpoint', () {
    const device = Device(name: '书房', host: '2001:db8::1', port: 48989);
    expect(device.displayAddress, '[2001:db8::1]:48989');
    expect(device.copyWith(port: Device.defaultPort).displayAddress, device.host);
  });

  test('URLs, option strings and invalid addresses cannot become targets', () {
    for (final value in [
      '',
      'https://pc.local',
      'pc:47990',
      '-version',
      'pc/path',
      '1.2.3.999',
      'pc..local',
      '[pc]',
      'user@pc',
      'pc\nother',
    ]) {
      expect(
        () => Device.normalizeHost(value),
        throwsFormatException,
        reason: value,
      );
    }
  });

  group('device list recovery', () {
    const key = 'sm_remote.devices.v1';

    setUp(() {
      final previous = SharedPreferencesAsyncPlatform.instance;
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
    });

    test('one bad entry or duplicate does not hide other devices', () async {
      final original = jsonEncode([
        {'name': '书房', 'host': 'Studio.local.'},
        {'name': '损坏', 'host': 'pc/path'},
        null,
        {'name': '重复', 'host': 'studio.local', 'port': 47989},
        {'name': '客厅', 'host': 'studio.local', 'port': 48989},
      ]);
      final prefs = SharedPreferencesAsync();
      await prefs.setString(key, original);
      final store = DeviceStore();
      final devices = await store.load();
      expect(devices.map((d) => d.name), ['书房', '客厅']);
      expect(store.hasSkippedRecords, isTrue);
      expect(await prefs.getString(key), original);
      await store.save(devices);
      await store.save([devices.last]);
      expect(await prefs.getString('$key.backup'), original);
      expect((await store.load()).single.name, '客厅');
      expect(store.hasSkippedRecords, isFalse);
    });

    test('unreadable JSON is preserved before a new list is saved', () async {
      final prefs = SharedPreferencesAsync();
      for (final original in ['[{', '{}']) {
        await prefs.setString(key, original);
        final store = DeviceStore();
        expect(await store.load(), isEmpty);
        expect(store.hasSkippedRecords, isTrue);
        await store.save([const Device(name: '电脑', host: 'pc.local')]);
        expect(await prefs.getString('$key.backup'), original);
        expect((await DeviceStore().load()).single.host, 'pc.local');
      }
    });
  });

  test('old records keep the host and discard the selected application', () {
    final loaded = Device.fromJson({
      'name': '工作站',
      'host': 'studio.local',
      'app': '我的桌面',
    });
    expect(loaded.name, '工作站');
    expect(loaded.host, 'studio.local');
    expect(loaded.os, DeviceOs.unknown);
    expect(loaded.toJson(), isNot(contains('app')));
    expect(loaded.copyWith(lastSeenHostname: '新主机').name, '工作站');
    expect(
      () => Device.fromJson({'name': '工作站', 'host': null}),
      throwsFormatException,
    );
  });

  test('local aliases survive matching host names, reload and later discovery', () {
    final host = Device.fromJson({
      'name': '原设备',
      'host': 'studio.local',
      'lastSeenHostname': '原设备',
    });
    expect(host.copyWith(lastSeenHostname: '书房').name, '书房');
    final renamed = host.copyWith(name: '  书房  ').copyWith(lastSeenHostname: '书房');
    final reloaded = Device.fromJson(renamed.toJson());
    final refreshed = reloaded.copyWith(lastSeenHostname: '办公室');
    expect(refreshed.name, '书房');
    expect(refreshed.defaultName, '办公室');
    final reset = Device.fromJson(refreshed.copyWith(name: '').toJson());
    expect(reset.name, '办公室');
    expect(reset.copyWith(lastSeenHostname: '客厅').name, '客厅');
  });

  test('enriched device fields, quick apps and stream overrides round-trip', () {
    final device = Device(
      name: '主力台式机',
      host: '192.168.1.50',
      port: 48989,
      os: DeviceOs.windows,
      macAddress: Device.normalizeMac('aa-bb-cc-dd-ee-ff'),
      quickApps: const [QuickApp(name: 'Terminal', label: '终端', icon: 'terminal')],
      streamOverride: const StreamSettings(
        width: 2560,
        height: 1440,
        fps: 120,
        bitrate: 30000,
      ),
    );
    final decoded = Device.fromJson(device.toJson());
    expect(decoded.port, 48989);
    expect(decoded.displayAddress, '192.168.1.50:48989');
    expect(decoded.os, DeviceOs.windows);
    expect(decoded.macAddress, 'AA:BB:CC:DD:EE:FF');
    expect(decoded.quickApps.single.name, 'Terminal');
    expect(decoded.quickApps.single.label, '终端');
    expect(decoded.streamOverride?.width, 2560);
    expect(decoded.streamOverride?.fps, 120);
    expect(decoded.streamOverride?.bitrate, 30000);
  });

  test('invalid optional fields leave the host and usable settings intact', () {
    final device = Device.fromJson({
      'name': '书房',
      'host': 'studio.local',
      'os': 2,
      'macAddress': false,
      'lastConnectedAt': 8640000000000001,
      'streamOverride': {'displayMode': 1, 'videoDecoder': [], 'fps': 90},
    });
    expect(device.name, '书房');
    expect(device.host, 'studio.local');
    expect(device.os, DeviceOs.unknown);
    expect(device.macAddress, isNull);
    expect(device.lastConnectedAt, isNull);
    expect(device.streamOverride?.fps, 90);
    expect(device.streamOverride?.displayMode, DesktopDisplayMode.windowed);
    expect(device.streamOverride?.videoDecoder, DesktopVideoDecoder.auto);
  });

  test('MAC normalization and Wake-on-LAN magic packet generation', () {
    expect(Device.normalizeMac('aabbccddeeff'), 'AA:BB:CC:DD:EE:FF');
    expect(Device.tryNormalizeMac('00:00:00:00:00:00'), isNull);
    expect(() => Device.normalizeMac('00-00-00-00-00-00'), throwsFormatException);
    expect(() => WakeOnLan.buildMagicPacket('000000000000'), throwsFormatException);
    expect(() => Device.normalizeMac('invalid-mac'), throwsFormatException);
    expect(Device.normalizePort(''), 47989);
    expect(Device.normalizePort('48989'), 48989);
    expect(() => Device.normalizePort('70000'), throwsFormatException);

    final packet = WakeOnLan.buildMagicPacket('01:23:45:67:89:AB');
    expect(packet.length, 102);
    expect(packet.sublist(0, 6), List.filled(6, 0xFF));
    expect(packet.sublist(6, 12), [0x01, 0x23, 0x45, 0x67, 0x89, 0xAB]);
    expect(packet.sublist(96, 102), [0x01, 0x23, 0x45, 0x67, 0x89, 0xAB]);
  });

  test('OS inference handles common desktop hostnames and GPUs', () {
    expect(DeviceOs.infer(hostname: 'DESKTOP-M903A1N'), DeviceOs.windows);
    expect(
      DeviceOs.infer(hostname: 'SM Remote (DESKTOP-M903A1N)'),
      DeviceOs.windows,
    );
    expect(DeviceOs.infer(hostname: 'SM Remote (Mac-mini)'), DeviceOs.macos);
    expect(DeviceOs.infer(hostname: 'Mac-mini', gpuType: 'Apple M2'), DeviceOs.macos);
    expect(DeviceOs.infer(hostname: 'ubuntu-workstation'), DeviceOs.linux);
  });

  test('mDNS SRV parser extracts custom Sunshine ports and ignores truncated data', () {
    // Minimal mDNS response header (1 answer, SRV record type 33 with port 48989 = 0xBF5D).
    final packet = Uint8List.fromList([
      0x00, 0x00, 0x84, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00,
      // Name: "pc" + root 0
      0x02, 0x70, 0x63, 0x00,
      // Type SRV (33), Class IN (1), TTL (120), RDLength (8)
      0x00, 0x21, 0x00, 0x01, 0x00, 0x00, 0x00, 0x78, 0x00, 0x08,
      // Priority (0), Weight (0), Port (48989), Target (root 0 + 1 pad)
      0x00, 0x00, 0x00, 0x00, 0xbf, 0x5d, 0x00, 0x00,
    ]);
    expect(LanDiscovery.parseMdnsSrvPorts(packet), [48989]);
    expect(LanDiscovery.parseMdnsSrvPorts(Uint8List.fromList([0, 1, 2])), isEmpty);
  });
}
