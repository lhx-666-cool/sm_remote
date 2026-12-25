import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

import 'stream_config.dart';

enum DeviceOs {
  windows('windows', 'Windows'),
  macos('macos', 'macOS'),
  linux('linux', 'Linux'),
  android('android', 'Android'),
  unknown('unknown', '电脑');

  const DeviceOs(this.id, this.label);
  final String id;
  final String label;

  static DeviceOs fromId(String? value) =>
      values.firstWhere((e) => e.id == value, orElse: () => unknown);

  static DeviceOs infer({String? hostname, String? gpuType}) {
    var lowerHost = (hostname ?? '').trim().toLowerCase();
    // Older hosts advertised their default name as SM Remote (hostname).
    const prefix = 'sm remote (';
    if (lowerHost.startsWith(prefix) && lowerHost.endsWith(')')) {
      lowerHost = lowerHost.substring(prefix.length, lowerHost.length - 1);
    }
    final lowerGpu = (gpuType ?? '').toLowerCase();
    if (lowerGpu.contains('apple') ||
        lowerHost.contains('macbook') ||
        lowerHost.contains('mac mini') ||
        lowerHost.contains('mac-mini') ||
        lowerHost.contains('imac') ||
        lowerHost.contains('mac-studio')) {
      return macos;
    }
    if (lowerHost.startsWith('desktop-') ||
        lowerHost.startsWith('laptop-') ||
        lowerHost.startsWith('win')) {
      return windows;
    }
    if (lowerHost.contains('ubuntu') ||
        lowerHost.contains('arch') ||
        lowerHost.contains('debian') ||
        lowerHost.contains('fedora') ||
        lowerHost.contains('linux')) {
      return linux;
    }
    return unknown;
  }
}

class QuickApp {
  const QuickApp({
    required this.name,
    String? label,
    this.icon = 'app',
  }) : label = label ?? name;

  final String name;
  final String label;
  final String icon;

  Map<String, String> toJson() => {
    'name': name,
    'label': label,
    'icon': icon,
  };

  static QuickApp? fromJson(Object? json) {
    if (json case {'name': String name} when name.trim().isNotEmpty) {
      final cleanName = name.trim();
      final label = json['label'];
      final icon = json['icon'];
      return QuickApp(
        name: cleanName,
        label: label is String && label.trim().isNotEmpty
            ? label.trim()
            : cleanName,
        icon: icon is String && icon.isNotEmpty ? icon : 'app',
      );
    }
    return null;
  }
}

class DeviceProbeResult {
  const DeviceProbeResult({
    required this.online,
    this.latencyMs,
    this.hostname,
    this.macAddress,
    this.appVersion,
    this.gpuType,
    this.busy = false,
    this.uniqueId,
  });

  static const offline = DeviceProbeResult(online: false);

  final bool online;
  final int? latencyMs;
  final String? hostname;
  final String? macAddress;
  final String? appVersion;
  final String? gpuType;
  final bool busy;
  final String? uniqueId;
}

typedef DeviceChange = Device Function(Device current);

class Device {
  const Device({
    required this.name,
    required this.host,
    bool? hasCustomName,
    this.port = defaultPort,
    this.os = DeviceOs.unknown,
    this.macAddress,
    this.lastSeenHostname,
    this.quickApps = const [],
    this.streamOverride,
    this.lastConnectedAt,
  }) : hasCustomName = hasCustomName ?? name != (lastSeenHostname ?? host);

  static const defaultPort = 47989;

  final String name;
  final String host;
  final bool hasCustomName;
  final int port;
  final DeviceOs os;
  final String? macAddress;
  final String? lastSeenHostname;
  final List<QuickApp> quickApps;
  final StreamSettings? streamOverride;
  final int? lastConnectedAt;

  String get defaultName => lastSeenHostname ?? host;
  String get targetKey => '$host:$port';
  String get displayAddress {
    if (port == defaultPort) return host;
    return host.contains(':') ? '[$host]:$port' : '$host:$port';
  }

  static final _label = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
  static final _hexOnly = RegExp(r'^[0-9a-fA-F]{12}$');

  static String normalizeHost(String raw) {
    const invalid = FormatException(
      '请输入 IP 地址或主机名，例如 192.168.1.20。请勿填写网址、端口或路径。',
    );
    var host = raw.trim().toLowerCase();
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
      if (!host.contains(':')) throw invalid;
    }
    // Both native clients accept literal addresses and ordinary DNS names.
    final ip = InternetAddress.tryParse(host);
    if (ip != null && !host.contains('%')) return ip.address;
    if (host.endsWith('.')) host = host.substring(0, host.length - 1);
    if (host.length > 253 ||
        RegExp(r'^[0-9.]+$').hasMatch(host) ||
        !host.split('.').every(_label.hasMatch)) {
      throw invalid;
    }
    return host;
  }

  static int normalizePort(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return defaultPort;
    final parsed = int.tryParse(trimmed);
    if (parsed == null || parsed < 1 || parsed > 65535) {
      throw const FormatException('端口号须为 1–65535');
    }
    return parsed;
  }

  static String? normalizeMac(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final hex = trimmed.replaceAll(RegExp(r'[:-]'), '');
    if (!_hexOnly.hasMatch(hex) || hex == '000000000000') {
      throw const FormatException('MAC 地址格式无效，请输入如 AA:BB:CC:DD:EE:FF');
    }
    final upper = hex.toUpperCase();
    return [
      for (var i = 0; i < 12; i += 2) upper.substring(i, i + 2),
    ].join(':');
  }

  static String? tryNormalizeMac(String? raw) {
    try {
      return normalizeMac(raw);
    } on FormatException {
      return null;
    }
  }

  /// A non-empty [name] sets a local alias. An empty name resumes tracking
  /// the last advertised hostname, falling back to the address while offline.
  Device copyWith({
    String? name,
    String? host,
    int? port,
    DeviceOs? os,
    String? macAddress,
    bool clearMacAddress = false,
    String? lastSeenHostname,
    List<QuickApp>? quickApps,
    StreamSettings? streamOverride,
    bool clearStreamOverride = false,
    int? lastConnectedAt,
  }) {
    final label = name?.trim();
    final custom = label == null ? hasCustomName : label.isNotEmpty;
    final address = host ?? this.host;
    final hostname = lastSeenHostname ?? this.lastSeenHostname;
    return Device(
      name: custom ? (label ?? this.name) : (hostname ?? address),
      hasCustomName: custom,
      host: address,
      port: port ?? this.port,
      os: os ?? this.os,
      macAddress: clearMacAddress ? null : (macAddress ?? this.macAddress),
      lastSeenHostname: hostname,
      quickApps: quickApps ?? this.quickApps,
      streamOverride: clearStreamOverride
          ? null
          : (streamOverride ?? this.streamOverride),
      lastConnectedAt: lastConnectedAt ?? this.lastConnectedAt,
    );
  }

  Future<DeviceProbeResult> probe({
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    try {
      return await _probe(client).timeout(timeout);
    } on Exception {
      return DeviceProbeResult.offline;
    } finally {
      client.close(force: true);
    }
  }

  Future<DeviceProbeResult> _probe(HttpClient client) async {
    final stopwatch = Stopwatch()..start();
    final uri = Uri(
      scheme: 'http',
      host: host,
      port: port,
      path: '/serverinfo',
      queryParameters: const {'uniqueid': '0123456789ABCDEF'},
    );
    final request = await client.getUrl(uri);
    request.followRedirects = false;
    final response = await request.close();
    if (response.statusCode != 200) return DeviceProbeResult.offline;
    final body = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (body.length + chunk.length > 65536) return DeviceProbeResult.offline;
      body.add(chunk);
    }
    stopwatch.stop();
    final root = XmlDocument.parse(utf8.decode(body.takeBytes())).rootElement;
    if (root.localName != 'root' ||
        root.getAttribute('status_code') != '200' ||
        root.getElement('appversion') == null ||
        root.getElement('uniqueid') == null) {
      return DeviceProbeResult.offline;
    }
    String? textOf(String tag) {
      final value = root.getElement(tag)?.innerText.trim();
      return value == null || value.isEmpty ? null : value;
    }

    final state = textOf('state') ?? '';
    return DeviceProbeResult(
      online: true,
      latencyMs: stopwatch.elapsedMilliseconds.clamp(1, 9999),
      hostname: textOf('hostname'),
      macAddress: tryNormalizeMac(textOf('mac')),
      appVersion: textOf('appversion'),
      gpuType: textOf('gputype'),
      busy: state.endsWith('_SERVER_BUSY'),
      uniqueId: textOf('uniqueid'),
    );
  }

  Map<String, Object?> toJson() => {
    'name': name,
    'host': host,
    'hasCustomName': hasCustomName,
    if (port != defaultPort) 'port': port,
    if (os != DeviceOs.unknown) 'os': os.id,
    if (macAddress != null) 'macAddress': macAddress,
    if (lastSeenHostname != null) 'lastSeenHostname': lastSeenHostname,
    if (quickApps.isNotEmpty)
      'quickApps': quickApps.map((app) => app.toJson()).toList(),
    if (streamOverride != null) 'streamOverride': streamOverride!.toJson(),
    if (lastConnectedAt != null) 'lastConnectedAt': lastConnectedAt,
  };

  static Device fromJson(Object? json) {
    if (json case {'name': String name, 'host': String host}
        when name.trim().isNotEmpty) {
      final map = json as Map;
      final rawApps = map['quickApps'];
      final apps = <QuickApp>[
        if (rawApps is List)
          for (final item in rawApps)
            if (QuickApp.fromJson(item) case final QuickApp app) app,
      ];
      final rawStream = map['streamOverride'];
      final rawPort = map['port'];
      final rawOs = map['os'];
      final rawMac = map['macAddress'];
      final connectedAt = map['lastConnectedAt'];
      return Device(
        name: name.trim(),
        host: normalizeHost(host),
        // Older records infer the choice once from the previous hostname.
        hasCustomName: switch (map['hasCustomName']) {
          final bool value => value,
          _ => null,
        },
        port: rawPort is int && rawPort >= 1 && rawPort <= 65535
            ? rawPort
            : defaultPort,
        os: rawOs is String ? DeviceOs.fromId(rawOs) : DeviceOs.unknown,
        macAddress: rawMac is String ? tryNormalizeMac(rawMac) : null,
        lastSeenHostname: switch (map['lastSeenHostname']) {
          final String value when value.trim().isNotEmpty => value.trim(),
          _ => null,
        },
        quickApps: apps,
        streamOverride: rawStream is Map
            ? StreamSettings.fromJson(rawStream)
            : null,
        // DateTime accepts at most 100 million days from the Unix epoch.
        lastConnectedAt: connectedAt is int &&
                connectedAt >= 0 &&
                connectedAt <= 100000000 * Duration.millisecondsPerDay
            ? connectedAt
            : null,
      );
    }
    throw const FormatException('设备记录无效');
  }
}

class DeviceStore {
  static const _key = 'sm_remote.devices.v1';
  final _preferences = SharedPreferencesAsync();
  String? _originalData;

  bool get hasSkippedRecords => _originalData != null;

  Future<List<Device>> load() async {
    final data = await _preferences.getString(_key);
    _originalData = null;
    if (data == null) return [];
    Object? decoded;
    try {
      decoded = jsonDecode(data);
    } on FormatException {
      // Keep the original, just as for a non-list JSON value below.
    }
    if (decoded is! List) {
      _originalData = data;
      return [];
    }
    final devices = <Device>[];
    final targets = <String>{};
    for (final record in decoded) {
      try {
        final device = Device.fromJson(record);
        if (targets.add(device.targetKey)) devices.add(device);
      } on FormatException {
        // One malformed entry must not block access to the other devices.
      }
    }
    if (devices.length != decoded.length) _originalData = data;
    return devices;
  }

  Future<void> save(List<Device> devices) async {
    // Background refreshes can save before the user makes the first edit.
    if (_originalData case final String original) {
      await _preferences.setString('$_key.backup', original);
      _originalData = null;
    }
    await _preferences.setString(_key, jsonEncode(devices));
  }
}
