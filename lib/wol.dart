import 'dart:io';
import 'dart:typed_data';

import 'device.dart';

class WakeOnLan {
  static Uint8List buildMagicPacket(String macAddress) {
    final normalized = Device.normalizeMac(macAddress);
    if (normalized == null) {
      throw const FormatException('请先填写 MAC 地址');
    }
    final bytes = [
      for (final part in normalized.split(':')) int.parse(part, radix: 16),
    ];
    final packet = Uint8List(6 + 16 * 6);
    for (var i = 0; i < 6; i++) {
      packet[i] = 0xFF;
    }
    for (var i = 0; i < 16; i++) {
      packet.setRange(6 + i * 6, 6 + (i + 1) * 6, bytes);
    }
    return packet;
  }

  static Future<void> wake(String macAddress, {String? hostHint}) async {
    final packet = buildMagicPacket(macAddress);
    final targets = <InternetAddress>{InternetAddress('255.255.255.255')};
    if (hostHint != null) {
      final parsed = InternetAddress.tryParse(hostHint.trim());
      if (parsed != null && parsed.type == InternetAddressType.IPv4) {
        final octets = parsed.rawAddress;
        targets.add(
          InternetAddress('${octets[0]}.${octets[1]}.${octets[2]}.255'),
        );
        targets.add(parsed);
      }
    }
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    try {
      socket.broadcastEnabled = true;
      for (final target in targets) {
        socket.send(packet, target, 9);
      }
    } finally {
      socket.close();
    }
  }
}
