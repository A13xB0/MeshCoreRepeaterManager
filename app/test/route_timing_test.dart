import 'dart:io';
import 'dart:typed_data';

import 'package:companion_client/companion_client.dart';
import 'package:device_link/device_link.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_protocol/mesh_protocol.dart';

import 'package:meshcore_repeater_manager/app_state.dart';
import 'package:meshcore_repeater_manager/services/update_flow.dart';

const _ukNarrow = RadioParams(
    frequencyHz: 869618000,
    bandwidthHz: 62500,
    spreadingFactor: 8,
    codingRate: 8);

Contact _repeater({required int hops}) => Contact(
      publicKey: Uint8List(32)..[0] = 0x05,
      name: 'relay test',
      advType: advTypeRepeater,
      outPathLen: PathUtils.encodePathLen(3, hops),
      outPath: Uint8List(3 * hops),
    );

void main() {
  test('route timing is off by default and keeps the caller timeouts',
      () async {
    final link = FakeDeviceLink(radioParams_: _ukNarrow);
    final flow = UpdateFlow(client: CompanionClient(link), link: link);
    expect(flow.routeTiming, isFalse);
    expect(
        await flow.replyTimeout(
            _repeater(hops: 2), const Duration(seconds: 3)),
        const Duration(seconds: 3));
  });

  test('route timing lengthens reply timeouts over relays on a slow preset',
      () async {
    final link = FakeDeviceLink(radioParams_: _ukNarrow);
    final flow = UpdateFlow(client: CompanionClient(link), link: link)
      ..routeTiming = true;
    final twoHops = await flow.replyTimeout(
        _repeater(hops: 2), const Duration(seconds: 3));
    expect(twoHops, greaterThan(const Duration(seconds: 10)));
    // Zero hop is left alone even when the option is on.
    expect(
        await flow.replyTimeout(
            _repeater(hops: 0), const Duration(seconds: 3)),
        const Duration(seconds: 3));
  });

  test('the setting persists and does not drop the offline setting', () async {
    final support = await Directory.systemTemp.createTemp('route_timing');
    addTearDown(() => support.delete(recursive: true));

    final app = AppState()..applicationSupportDirectory = () async => support;
    await app.initServices();
    expect(app.routeTiming, isFalse);
    await app.setOfflineMode(true);
    await app.setRouteTiming(true);

    final again = AppState()..applicationSupportDirectory = () async => support;
    await again.initServices();
    expect(again.routeTiming, isTrue);
    expect(again.offlineMode, isTrue);

    // Turning offline mode off again keeps route timing.
    await again.setOfflineMode(false);
    final third = AppState()..applicationSupportDirectory = () async => support;
    await third.initServices();
    expect(third.routeTiming, isTrue);
    expect(third.offlineMode, isFalse);
  });
}
