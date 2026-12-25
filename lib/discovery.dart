import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'device.dart';

class DiscoveredHost {
  const DiscoveredHost({
    required this.host,
    required this.name,
    required this.os,
    this.port = Device.defaultPort,
    this.uniqueId,
    this.macAddress,
    this.latencyMs,
    this.gpuType,
    this.busy = false,
  });

  final String host;
  final int port;
  final String name;
  final DeviceOs os;
  final String? uniqueId;
  final String? macAddress;
  final int? latencyMs;
  final String? gpuType;
  final bool busy;
}

class LanDiscovery {
  static const _sunshinePort = Device.defaultPort;
  static const _mdnsGroup = '224.0.0.251';
  static const _mdnsPort = 5353;

  static Future<List<DiscoveredHost>> scan({
    Duration timeout = const Duration(milliseconds: 2500),
  }) async {
    final candidates = <(String host, int port)>{};
    final localInterfaces = <NetworkInterface>[];
    try {
      localInterfaces.addAll(
        await NetworkInterface.list(type: InternetAddressType.IPv4),
      );
    } on SocketException {
      // Ignore if interface enumeration fails; mDNS may still work.
    }

    // Launch mDNS query and local /24 Sunshine probe concurrently.
    final mdnsFuture = _queryMdns(
      const Duration(milliseconds: 1200),
    ).then(candidates.addAll);
    final subnetFuture = _scanLocalSubnets(
      localInterfaces,
    ).then((ips) => candidates.addAll([for (final ip in ips) (ip, _sunshinePort)]));
    await Future.wait([mdnsFuture, subnetFuture]);

    // Also include localhost if nothing else or if Sunshine runs locally.
    final hasAnyLocal = localInterfaces.any(
      (iface) => iface.addresses.any((addr) => !addr.isLoopback),
    );
    if (!hasAnyLocal) {
      candidates.add(('127.0.0.1', _sunshinePort));
    }

    final found = <DiscoveredHost>[];
    final seenIds = <String>{};
    final list = candidates.toList();
    const batchSize = 24;
    for (var i = 0; i < list.length; i += batchSize) {
      final slice = list.sublist(i, (i + batchSize).clamp(0, list.length));
      final results = await Future.wait([
        for (final target in slice) _probeCandidate(target.$1, target.$2, timeout),
      ]);
      for (final item in results) {
        if (item == null) continue;
        final dedupeKey = '${item.uniqueId ?? item.host}:${item.port}';
        if (seenIds.add(dedupeKey)) {
          found.add(item);
        }
      }
    }
    found.sort(
      (a, b) => (a.latencyMs ?? 9999).compareTo(b.latencyMs ?? 9999),
    );
    return found;
  }

  static Future<DiscoveredHost?> _probeCandidate(
    String host,
    int port,
    Duration timeout,
  ) async {
    final result = await Device(
      name: host,
      host: host,
      port: port,
    ).probe(timeout: timeout);
    if (!result.online) return null;
    final displayName = (result.hostname != null && result.hostname!.isNotEmpty)
        ? result.hostname!
        : host;
    return DiscoveredHost(
      host: host,
      port: port,
      name: displayName,
      os: DeviceOs.infer(hostname: result.hostname, gpuType: result.gpuType),
      uniqueId: result.uniqueId,
      macAddress: result.macAddress,
      latencyMs: result.latencyMs,
      gpuType: result.gpuType,
      busy: result.busy,
    );
  }

  static bool _isVirtualInterface(String name) {
    final lower = name.toLowerCase();
    return lower.startsWith('docker') ||
        lower.startsWith('br-') ||
        lower.startsWith('veth') ||
        lower.startsWith('virbr') ||
        lower.startsWith('tun') ||
        lower.startsWith('tap') ||
        lower.startsWith('wg') ||
        lower.startsWith('tailscale') ||
        lower.startsWith('zt') ||
        lower.startsWith('utun') ||
        lower.startsWith('vboxnet') ||
        lower.startsWith('vmnet');
  }

  static Future<Set<String>> _scanLocalSubnets(
    List<NetworkInterface> interfaces,
  ) async {
    final prioritized = <String>{};
    final secondary = <String>{};
    for (final iface in interfaces) {
      if (_isVirtualInterface(iface.name)) continue;
      for (final addr in iface.addresses) {
        if (addr.isLoopback) continue;
        final parts = addr.address.split('.');
        if (parts.length != 4) continue;
        final a = int.tryParse(parts[0]) ?? 0;
        final b = int.tryParse(parts[1]) ?? 0;
        final prefix = '${parts[0]}.${parts[1]}.${parts[2]}';
        if ((a == 192 && b == 168) || a == 10) {
          prioritized.add(prefix);
        } else if (a == 172 && b >= 16 && b <= 31) {
          secondary.add(prefix);
        }
      }
    }
    final subnets = [...prioritized, ...secondary].take(3);
    final responsive = <String>{};
    for (final prefix in subnets) {
      const batch = 64;
      for (var start = 1; start <= 254; start += batch) {
        final end = (start + batch - 1).clamp(1, 254);
        await Future.wait([
          for (var hostOctet = start; hostOctet <= end; hostOctet++)
            _checkTcpPort('$prefix.$hostOctet', responsive),
        ]);
      }
    }
    return responsive;
  }

  static Future<void> _checkTcpPort(String ip, Set<String> responsive) async {
    try {
      final socket = await Socket.connect(
        ip,
        _sunshinePort,
        timeout: const Duration(milliseconds: 350),
      );
      socket.destroy();
      responsive.add(ip);
    } on SocketException {
      // Host not listening on Sunshine HTTP port.
    } on TimeoutException {
      // Timed out.
    }
  }

  static Future<Set<(String, int)>> _queryMdns(Duration window) async {
    final targets = <(String, int)>{};
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.multicastHops = 255;
      final query = _buildPtrQuery('_nvstream._tcp.local');
      socket.send(query, InternetAddress(_mdnsGroup), _mdnsPort);
      final completer = Completer<void>();
      final timer = Timer(window, () {
        if (!completer.isCompleted) completer.complete();
      });
      final sub = socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        for (var datagram = socket?.receive();
            datagram != null;
            datagram = socket?.receive()) {
          if (datagram.address.type == InternetAddressType.IPv4 &&
              !datagram.address.isLoopback) {
            final parsedPorts = parseMdnsSrvPorts(datagram.data);
            if (parsedPorts.isEmpty) {
              targets.add((datagram.address.address, _sunshinePort));
            } else {
              for (final p in parsedPorts) {
                targets.add((datagram.address.address, p));
              }
            }
          }
        }
      });
      await completer.future;
      timer.cancel();
      await sub.cancel();
    } on SocketException {
      // Multicast may be unavailable on restricted networks.
    } finally {
      socket?.close();
    }
    return targets;
  }

  /// Extracts SRV ports from a standard DNS/mDNS response packet safely.
  static List<int> parseMdnsSrvPorts(Uint8List data) {
    if (data.length < 12) return const [];
    final qdCount = (data[4] << 8) | data[5];
    final anCount = (data[6] << 8) | data[7];
    final nsCount = (data[8] << 8) | data[9];
    final arCount = (data[10] << 8) | data[11];
    final totalRr = anCount + nsCount + arCount;
    var offset = 12;

    int? skipName(int pos) {
      var p = pos;
      var steps = 0;
      while (p < data.length && steps++ < 128) {
        final len = data[p];
        if (len == 0) return p + 1;
        if ((len & 0xC0) == 0xC0) {
          return p + 2 <= data.length ? p + 2 : null;
        }
        if ((len & 0xC0) != 0) return null;
        p += 1 + len;
      }
      return null;
    }

    for (var i = 0; i < qdCount; i++) {
      final next = skipName(offset);
      if (next == null || next + 4 > data.length) return const [];
      offset = next + 4;
    }

    final ports = <int>[];
    for (var i = 0; i < totalRr; i++) {
      final afterName = skipName(offset);
      if (afterName == null || afterName + 10 > data.length) break;
      final type = (data[afterName] << 8) | data[afterName + 1];
      final rdLen = (data[afterName + 8] << 8) | data[afterName + 9];
      final rdataStart = afterName + 10;
      final rdataEnd = rdataStart + rdLen;
      if (rdataEnd > data.length) break;
      // DNS SRV record (type 33): priority(2) + weight(2) + port(2) + target
      if (type == 33 && rdLen >= 6) {
        final port = (data[rdataStart + 4] << 8) | data[rdataStart + 5];
        if (port >= 1 && port <= 65535 && !ports.contains(port)) {
          ports.add(port);
        }
      }
      offset = rdataEnd;
    }
    return ports;
  }

  static Uint8List _buildPtrQuery(String name) {
    final out = BytesBuilder(copy: false);
    // Transaction ID=0, Flags=0, Questions=1, Answer/Auth/Add=0.
    out.add(const [0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
    for (final label in name.split('.')) {
      final bytes = utf8.encode(label);
      out.addByte(bytes.length);
      out.add(bytes);
    }
    out.addByte(0);
    // QTYPE = PTR (12), QCLASS = IN (1)
    out.add(const [0, 12, 0, 1]);
    return out.toBytes();
  }
}
