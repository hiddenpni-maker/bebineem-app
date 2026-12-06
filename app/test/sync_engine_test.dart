import 'package:bebineem/core/sync_engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SyncEngine', () {
    test('picks the lowest-RTT sample for the clock offset', () {
      final SyncEngine e = SyncEngine();
      e.addSample(1000, 1400, 1200);
      e.addSample(2000, 2550, 2020);
      expect(e.offsetMs, closeTo(540, 0.001));
    });

    test('rejects absurd round trips', () {
      final SyncEngine e = SyncEngine();
      e.addSample(0, 1000, 9000);
      expect(e.offsetMs, 0);
    });

    test('paused rooms keep the exact position', () {
      final SyncEngine e = SyncEngine();
      expect(
        e.targetPosition(
            position: 42.5, serverTime: 1000, playing: false, localNowMs: 99999),
        42.5,
      );
    });

    test('playing rooms extrapolate elapsed server time', () {
      final SyncEngine e = SyncEngine();
      e.addSample(1000, 1000, 1000);
      final double t = e.targetPosition(
        position: 10,
        serverTime: 5000,
        playing: true,
        localNowMs: 7000,
      );
      expect(t, closeTo(12.0, 0.01));
    });

    test('rate is applied to extrapolation', () {
      final SyncEngine e = SyncEngine();
      e.addSample(0, 0, 0);
      final double t = e.targetPosition(
          position: 0, serverTime: 0, playing: true, rate: 2.0, localNowMs: 4000);
      expect(t, closeTo(8.0, 0.01));
    });

    test('shouldSeek only above the 0.6s threshold', () {
      final SyncEngine e = SyncEngine();
      expect(e.shouldSeek(10.0, 10.3), isFalse);
      expect(e.shouldSeek(10.0, 11.0), isTrue);
    });

    test('never returns a negative position', () {
      final SyncEngine e = SyncEngine();
      expect(e.targetPosition(position: -5, serverTime: 0, playing: false), 0);
    });

    test('reset clears the offset', () {
      final SyncEngine e = SyncEngine();
      e.addSample(0, 500, 100);
      expect(e.offsetMs, isNot(0));
      e.reset();
      expect(e.offsetMs, 0);
    });
  });
}