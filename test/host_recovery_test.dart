import 'package:flutter_test/flutter_test.dart';
import 'package:sm_remote/host_recovery.dart';

void main() {
  testWidgets(
    'repeated crashes immediately after readiness exhaust the same budget',
    (tester) async {
      final recovery = HostRecovery();
      addTearDown(recovery.cancel);
      for (final seconds in [2, 5, 15, 30, 60]) {
        bool? allowed;
        final pending = recovery.schedule()!.then((value) => allowed = value);
        await tester.pump(
          Duration(seconds: seconds) - const Duration(milliseconds: 1),
        );
        expect(allowed, isNull);
        await tester.pump(const Duration(milliseconds: 1));
        expect(await pending, isTrue);
        recovery.ready();
        await tester.pump(const Duration(seconds: 40));
      }
      expect(recovery.schedule(), isNull);
      recovery.cancel();
      final manualRestart = recovery.schedule();
      await tester.pump(const Duration(seconds: 2));
      expect(await manualRestart, isTrue);
    },
  );

  testWidgets(
    'a failed relaunch consumes a retry and stop interrupts the next delay',
    (tester) async {
      final recovery = HostRecovery();
      final first = recovery.schedule();
      await tester.pump(const Duration(seconds: 2));
      expect(await first, isTrue);
      final retry = recovery.schedule();
      expect(recovery.attempt, 2);
      recovery.cancel();
      await tester.pump();
      expect(await retry, isFalse);
      await tester.pump(const Duration(minutes: 3));
      expect(recovery.attempt, isNull);
    },
  );

  testWidgets('failed launches without a ready signal eventually stop', (
    tester,
  ) async {
    final recovery = HostRecovery();
    addTearDown(recovery.cancel);
    for (var attempt = 1; attempt <= recovery.limit; attempt++) {
      final retry = recovery.schedule();
      expect(recovery.attempt, attempt);
      await tester.pump(const Duration(minutes: 1));
      expect(await retry, isTrue);
    }
    expect(recovery.schedule(), isNull);
  });

  testWidgets('a stop at the end of a delay cannot shorten a later recovery', (
    tester,
  ) async {
    final recovery = HostRecovery();
    final retry = recovery.schedule();
    await tester.pump(const Duration(seconds: 2));
    expect(await retry, isTrue);
    recovery.cancel();
    recovery.ready();
    bool? allowed;
    final later = recovery.schedule()!.then((value) => allowed = value);
    await tester.pump(const Duration(seconds: 1));
    expect(allowed, isNull);
    recovery.cancel();
    expect(await later, isFalse);
  });

  testWidgets(
    'stable uptime restores fast recovery, including after a failed attempt',
    (tester) async {
      final recovery = HostRecovery();
      addTearDown(recovery.cancel);
      final first = recovery.schedule();
      await tester.pump(const Duration(seconds: 2));
      expect(await first, isTrue);
      final second = recovery.schedule();
      await tester.pump(const Duration(seconds: 5));
      expect(await second, isTrue);
      recovery.ready();
      expect(recovery.attempt, isNull);
      await tester.pump(HostRecovery.stablePeriod);
      final next = recovery.schedule();
      expect(recovery.attempt, 1);
      await tester.pump(const Duration(seconds: 2));
      expect(await next, isTrue);
    },
  );
}
