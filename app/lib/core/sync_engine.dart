/// NTP-style clock calibration + playback target maths. Pure Dart, fully testable.
class ClockSample {
  const ClockSample(this.offsetMs, this.rttMs);
  final double offsetMs;
  final int rttMs;
}

class SyncEngine {
  double _offsetMs = 0;
  final List<ClockSample> _samples = <ClockSample>[];

  double get offsetMs => _offsetMs;

  /// Hard seek when drift exceeds this many seconds.
  static const double seekThreshold = 0.6;

  /// Feed one round trip: t0 = local send, serverTs = server stamp, t1 = local receive.
  void addSample(int t0, int serverTs, int t1) {
    final int rtt = t1 - t0;
    if (rtt < 0 || rtt > 4000) return;
    _samples.add(ClockSample(serverTs + rtt / 2 - t1, rtt));
    if (_samples.length > 9) _samples.removeAt(0);
    final List<ClockSample> sorted = List<ClockSample>.from(_samples)
      ..sort((ClockSample a, ClockSample b) => a.rttMs.compareTo(b.rttMs));
    _offsetMs = sorted.first.offsetMs; // lowest-latency sample wins
  }

  void reset() {
    _samples.clear();
    _offsetMs = 0;
  }

  int serverNow({int? localNowMs}) =>
      (localNowMs ?? DateTime.now().millisecondsSinceEpoch) + _offsetMs.round();

  /// Where playback should be right now, given a server sync packet.
  double targetPosition({
    required double position,
    required int serverTime,
    required bool playing,
    double rate = 1.0,
    int? localNowMs,
  }) {
    if (!playing) return position < 0 ? 0 : position;
    final double elapsed = (serverNow(localNowMs: localNowMs) - serverTime) / 1000.0 * rate;
    final double target = position + (elapsed > 0 ? elapsed : 0);
    return target < 0 ? 0 : target;
  }

  bool shouldSeek(double current, double target) =>
      (current - target).abs() > seekThreshold;

  /// Convert the server countdown start into a local wall-clock instant.
  int countdownLocalStart(int serverStartAt) => serverStartAt - _offsetMs.round();
}