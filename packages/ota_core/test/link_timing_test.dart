import 'package:mesh_protocol/mesh_protocol.dart';
import 'package:ota_core/ota_core.dart';
import 'package:test/test.dart';

const ukNarrow = RadioParams(
    frequencyHz: 869618000,
    bandwidthHz: 62500,
    spreadingFactor: 8,
    codingRate: 8);
const fast = RadioParams(
    frequencyHz: 869525000,
    bandwidthHz: 250000,
    spreadingFactor: 7,
    codingRate: 5);

/// The pacing the app used before LinkTiming: one max-payload airtime plus a
/// 60 ms commit margin, never under 150 ms.
Duration oldPacing(RadioParams p) {
  final us = loraTimeOnAirMicros(
          payloadBytes: otaMaxPayload,
          spreadingFactor: p.spreadingFactor,
          bandwidthHz: p.bandwidthHz,
          codingRate: p.codingRate) +
      60000;
  final d = Duration(microseconds: us);
  return d > const Duration(milliseconds: 150)
      ? d
      : const Duration(milliseconds: 150);
}

void main() {
  test('zero hop keeps the old pacing, window and ask timeout', () {
    for (final p in [ukNarrow, fast]) {
      final t = LinkTiming.forRoute(p, hops: 0);
      expect(t.opSpacing, oldPacing(p));
      expect(t.windowSize, 16);
      expect(t.askSettle, const Duration(milliseconds: 100));
      expect(t.askTimeout, greaterThanOrEqualTo(LinkTiming.minAskTimeout));
    }
  });

  test('fast preset, zero hop: ask timeout is the old 10 s', () {
    expect(LinkTiming.forRoute(fast, hops: 0).askTimeout,
        const Duration(seconds: 10));
  });

  test('relays widen the spacing so the first relay can forward', () {
    final zero = LinkTiming.forRoute(ukNarrow, hops: 0);
    final one = LinkTiming.forRoute(ukNarrow, hops: 1);
    final air = one.opAirtime;
    // Op airtime + the relay's airtime + its mean wait (0.75 airtimes).
    expect(one.opSpacing.inMilliseconds,
        closeTo((air * 2.75).inMilliseconds, 2));
    expect(one.opSpacing, greaterThan(zero.opSpacing));
  });

  test('spacing stops growing after three relays', () {
    final three = LinkTiming.forRoute(ukNarrow, hops: 3);
    final six = LinkTiming.forRoute(ukNarrow, hops: 6);
    expect(six.opSpacing, three.opSpacing);
    expect(six.askTimeout, greaterThan(three.askTimeout));
  });

  test('window fits the time budget on slow routes, within bounds', () {
    for (var h = 1; h <= 6; h++) {
      final t = LinkTiming.forRoute(ukNarrow, hops: h);
      expect(t.windowSize, inInclusiveRange(4, 16));
      if (t.windowSize > LinkTiming.minWindow) {
        expect(t.opSpacing * t.windowSize,
            lessThanOrEqualTo(LinkTiming.windowBudget));
      }
    }
    // A fast preset still sends full windows over relays.
    expect(LinkTiming.forRoute(fast, hops: 2).windowSize, 16);
  });

  test('ask timeout grows with hops on a slow preset', () {
    final times = [
      for (var h = 0; h <= 4; h++)
        LinkTiming.forRoute(ukNarrow, hops: h).askTimeout
    ];
    for (var i = 1; i < times.length; i++) {
      expect(times[i], greaterThan(times[i - 1]));
    }
    // Three relays on UK Narrow need far longer than the old fixed 10 s.
    expect(times[3], greaterThan(const Duration(seconds: 20)));
  });

  test('zero hop keeps the caller timeout exactly, even on a slow preset', () {
    for (final p in [ukNarrow, fast]) {
      expect(
          LinkTiming.forRoute(p, hops: 0).replyTimeout(
              const Duration(seconds: 2),
              requestBytes: 24,
              replyBytes: 184),
          const Duration(seconds: 2));
    }
  });

  test('reply timeout is never shorter than the caller floor', () {
    final t = LinkTiming.forRoute(fast, hops: 1);
    expect(
        t.replyTimeout(const Duration(seconds: 3),
            requestBytes: 24, replyBytes: 24),
        const Duration(seconds: 3));
    final slow = LinkTiming.forRoute(ukNarrow, hops: 2);
    expect(
        slow.replyTimeout(const Duration(seconds: 3),
            requestBytes: 24, replyBytes: 120),
        greaterThan(const Duration(seconds: 10)));
  });

  test('a flood route is paced as three relays', () {
    final flood = LinkTiming.forRoute(ukNarrow, hops: null);
    final three = LinkTiming.forRoute(ukNarrow, hops: 3);
    expect(flood.opSpacing, three.opSpacing);
    expect(flood.describe(), contains('flood'));
  });
}
