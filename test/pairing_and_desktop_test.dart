import 'package:flutter_test/flutter_test.dart';
import 'package:sm_remote/desktop_session.dart';
import 'package:sm_remote/host_runtime.dart';

void main() {
  test('deduplicatePendingPairings keeps newest request per client and marks older duplicates stale', () {
    const oldReq = HostPeer(
      id: '00000000000000000000000000000001',
      name: 'Workstation',
      address: '192.168.1.20',
    );
    const otherClient = HostPeer(
      id: '00000000000000000000000000000002',
      name: 'Pixel 9',
      address: '192.168.1.30',
    );
    const retryReq = HostPeer(
      id: '00000000000000000000000000000003',
      name: 'Workstation',
      address: '192.168.1.20',
    );
    const sameNameDifferentIp = HostPeer(
      id: '00000000000000000000000000000004',
      name: 'Workstation',
      address: '192.168.1.40',
    );

    final split = HostRuntime.deduplicatePendingPairings([
      oldReq,
      otherClient,
      retryReq,
      sameNameDifferentIp,
    ]);

    expect(split.stale.map((e) => e.id), [oldReq.id]);
    expect(split.active.map((e) => e.id), [
      sameNameDifferentIp.id,
      retryReq.id,
      otherClient.id,
    ]);
  });

  test('DesktopStreamConfig merges valid toolbar reconnect settings and rejects invalid values', () {
    const initial = DesktopStreamConfig(
      width: 1920,
      height: 1080,
      fps: 60,
      bitrate: 8000,
      playHostAudio: false,
      absoluteMouse: true,
      viewOnly: false,
      displayMode: 'windowed',
      videoDecoder: 'auto',
      diagnostics: false,
    );

    final updated = initial.mergeReconnect({
      'width': 2560,
      'height': 1440,
      'fps': 120,
      'bitrate': 30000,
      'playHostAudio': true,
      'absoluteMouse': false,
      'viewOnly': true,
      'displayMode': 'borderless',
      'videoDecoder': 'hardware',
      'diagnostics': true,
    });

    expect(updated.width, 2560);
    expect(updated.height, 1440);
    expect(updated.fps, 120);
    expect(updated.bitrate, 30000);
    expect(updated.playHostAudio, isTrue);
    expect(updated.absoluteMouse, isFalse);
    expect(updated.viewOnly, isTrue);
    expect(updated.displayMode, 'borderless');
    expect(updated.videoDecoder, 'hardware');
    expect(updated.diagnostics, isTrue);

    final args = updated.toStreamArguments(
      '192.168.1.50',
      'Desktop',
      softwareOnlyOverride: false,
    );
    expect(args, containsAllInOrder(['--display-mode', 'borderless']));
    expect(args, contains('--view-only'));
    expect(args, containsAllInOrder(['--resolution', '2560x1440']));
    expect(args, containsAllInOrder(['--fps', '120']));
    expect(args, containsAllInOrder(['--bitrate', '30000']));
    expect(args, contains('--audio-on-host'));
    expect(args, contains('--no-absolute-mouse'));
    expect(args, contains('--performance-overlay'));
    expect(args, containsAllInOrder(['--video-decoder', 'hardware']));

    // Out-of-range / invalid values fall back to existing config.
    final sanitized = updated.mergeReconnect({
      'width': 10,
      'height': 99999,
      'fps': 1000,
      'bitrate': 50,
      'displayMode': 'invalid',
      'videoDecoder': 'unknown',
    });
    expect(sanitized.width, 2560);
    expect(sanitized.height, 1440);
    expect(sanitized.fps, 120);
    expect(sanitized.bitrate, 30000);
    expect(sanitized.displayMode, 'borderless');
    expect(sanitized.videoDecoder, 'hardware');
  });
}
