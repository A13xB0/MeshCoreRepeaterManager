import 'package:mesh_protocol/mesh_protocol.dart';

import 'wire.dart';

/// Transfer pacing and reply timeouts for one route, worked out from the
/// LoRa preset and the number of relays.
///
/// Fixed timings only hold on a fast preset at zero hop. On a slow preset
/// (UK Narrow: about 1.7 s per full op) each relay also waits a random
/// 0 to 5 x `direct.txdelay` (default 0.3) airtimes before forwarding, and it
/// cannot hear while it transmits. Ops sent one airtime apart then overrun the
/// first relay, and replies take longer than any fixed timeout.
///
/// Every value here is a floor raised for slow links: none is ever shorter
/// than the fixed values the app used before, so fast and direct links behave
/// exactly as they did.
class LinkTiming {
  LinkTiming({
    required this.spreadingFactor,
    required this.bandwidthHz,
    required this.codingRate,
    required this.hops,
    this.directTxDelayFactor = 0.3,
  });

  /// [hops] is the number of relays on the direct route: 0 = zero hop, null =
  /// no direct route (the request floods).
  factory LinkTiming.forRoute(RadioParams radio, {required int? hops}) =>
      LinkTiming(
        spreadingFactor: radio.spreadingFactor,
        bandwidthHz: radio.bandwidthHz,
        codingRate: radio.codingRate,
        hops: hops,
      );

  final int spreadingFactor;
  final int bandwidthHz;
  final int codingRate;
  final int? hops;

  /// The repeaters' `direct.txdelay`. Firmware default 0.3.
  final double directTxDelayFactor;

  /// The values used before this model existed, and still the minimums.
  static const Duration minAskTimeout = Duration(seconds: 10);
  static const Duration minOpSpacing = Duration(milliseconds: 150);
  static const Duration zeroHopSettle = Duration(milliseconds: 100);
  static const int maxWindow = 16;
  static const int minWindow = 4;

  /// How long one window may take to send before the app asks for a report.
  /// Long windows on a slow route let a lost op go unnoticed for minutes.
  static const Duration windowBudget = Duration(seconds: 60);

  /// Relays the pacing has to keep clear. Beyond three, a packet is far
  /// enough down the chain not to collide with the next one.
  int get _pipelineHops => (hops ?? 3).clamp(0, 3);

  /// Airtime of a packet carrying [onAirBytes] (header, path, MAC and
  /// encryption padding included).
  Duration airtime(int onAirBytes) => Duration(
      microseconds: loraTimeOnAirMicros(
        payloadBytes: onAirBytes,
        spreadingFactor: spreadingFactor,
        bandwidthHz: bandwidthHz,
        codingRate: codingRate,
      ));

  /// Airtime of the largest op packet (the same figure the app paced by
  /// before, so zero-hop spacing is unchanged).
  Duration get opAirtime => airtime(otaMaxPayload);

  /// One relay's share of a forwarded packet: its airtime plus the relay's
  /// mean random wait (half of 5 x factor).
  Duration _hopSlot(Duration air) => air * (1 + 2.5 * directTxDelayFactor);

  /// Gap between ops.
  ///
  /// Zero hop: one airtime plus a commit margin, as before. Over relays, the
  /// next op must not arrive while the first relay is still forwarding (it is
  /// deaf while it transmits) nor while the second and third are, since they
  /// can collide with it at the relay before them.
  Duration get opSpacing {
    final air = opAirtime;
    final d = _pipelineHops == 0
        ? air + const Duration(milliseconds: 60)
        : air + _hopSlot(air) * _pipelineHops;
    return d > minOpSpacing ? d : minOpSpacing;
  }

  /// Ops per window: as many as fit in [windowBudget], between [minWindow]
  /// and [maxWindow]. Zero hop keeps the full window.
  int get windowSize {
    if (_pipelineHops == 0) return maxWindow;
    final n = windowBudget.inMilliseconds ~/ opSpacing.inMilliseconds;
    return n.clamp(minWindow, maxWindow);
  }

  /// Time for the last op of a window to reach the node before the first ask.
  Duration get askSettle =>
      _pipelineHops == 0 ? zeroHopSettle : _hopSlot(opAirtime) * _pipelineHops;

  /// Expected round trip for a request of [requestBytes] answered with
  /// [replyBytes], using the companion firmware's own per-hop allowance
  /// (`calcDirectTimeoutMillisFor`: 500 ms + (airtime x 6 + 250 ms) per hop)
  /// in each direction. A flood uses its 16 x airtime allowance.
  Duration roundTrip({required int requestBytes, required int replyBytes}) {
    Duration leg(int bytes) {
      final air = airtime(bytes);
      final h = hops;
      if (h == null) return const Duration(milliseconds: 500) + air * 16;
      return const Duration(milliseconds: 500) +
          (air * 6 + const Duration(milliseconds: 250)) * (h + 1);
    }

    return leg(requestBytes) + leg(replyBytes);
  }

  /// Timeout for a request/reply exchange: the larger of [atLeast] and the
  /// modelled round trip. Zero hop keeps [atLeast] exactly: direct links
  /// already work with the fixed values, and a short probe there keeps a node
  /// that never answers from stalling sign-in.
  Duration replyTimeout(Duration atLeast,
      {required int requestBytes, required int replyBytes}) {
    if (hops == 0) return atLeast;
    final model = roundTrip(requestBytes: requestBytes, replyBytes: replyBytes);
    return model > atLeast ? model : atLeast;
  }

  /// On-air size of an OP_ASK request and its OP_REPORT reply (an encrypted
  /// REQ/RESPONSE datagram: one cipher block, MAC, hashes and header).
  static const int askOnAirBytes = 24;
  static const int reportOnAirBytes = 24;

  /// OP_ASK timeout. Over relays the ask can queue behind the tail of the
  /// window, so one op spacing is added.
  Duration get askTimeout {
    var model = roundTrip(requestBytes: askOnAirBytes, replyBytes: reportOnAirBytes);
    if (_pipelineHops > 0) model += opSpacing;
    return model > minAskTimeout ? model : minAskTimeout;
  }

  /// One-line summary for the log.
  String describe() {
    String s(Duration d) => '${(d.inMilliseconds / 1000).toStringAsFixed(1)}s';
    final route = hops == null ? 'flood' : '$hops hop${hops == 1 ? '' : 's'}';
    return 'SF$spreadingFactor ${(bandwidthHz / 1000).toStringAsFixed(1)} kHz, '
        '$route: op ${s(opAirtime)} on air, spacing ${s(opSpacing)}, '
        'window $windowSize, ask timeout ${s(askTimeout)}';
  }
}
