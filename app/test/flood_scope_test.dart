import 'dart:io';
import 'dart:typed_data';

import 'package:device_link/device_link.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_protocol/mesh_protocol.dart';

import 'package:meshcore_repeater_manager/app_state.dart';

void main() {
  test('region names are validated and normalised', () async {
    final app = AppState();
    expect(await app.setFloodScope('#SCO '), isTrue);
    expect(app.floodScope, 'sco');
    expect(await app.setFloodScope('sco fif'), isFalse);
    expect(app.floodScope, 'sco', reason: 'an invalid value keeps the old one');
    expect(await app.setFloodScope(''), isTrue);
    expect(app.floodScope, isEmpty);
  });

  test('the region persists alongside the offline setting', () async {
    final support = await Directory.systemTemp.createTemp('flood_scope');
    addTearDown(() => support.delete(recursive: true));
    final app = AppState()..applicationSupportDirectory = () async => support;
    await app.initServices();
    await app.setFloodScope('sco');
    await app.setOfflineMode(true);

    final again = AppState()..applicationSupportDirectory = () async => support;
    await again.initServices();
    expect(again.floodScope, 'sco');
    expect(again.offlineMode, isTrue);
  });

  for (final routed in [false, true]) {
    test(
        routed
            ? 'a sign-in on a saved route leaves the scope alone'
            : 'a flooded sign-in is scoped, then the scope is reset', () async {
      final link = FakeDeviceLink();
      final app = AppState()..tcpLinkFactory = (_, __) => link;
      await link.connect();
      // The repeater refuses the password at once, so the probe completes.
      link.frameHandler = (frame) {
        if (frame.isNotEmpty && frame[0] == cmdSendLogin) {
          link.simulatePush(Uint8List.fromList(
              [pushCodeLoginFail, 0, ...frame.sublist(1, 7)]));
        }
      };
      await app.connectTcp(host: 'companion', port: 5000);
      await app.setFloodScope('sco');
      app.selectTarget(Contact(
        publicKey: Uint8List(32)..[0] = 5,
        name: 'hill',
        advType: advTypeRepeater,
        outPathLen: routed ? PathUtils.encodePathLen(3, 1) : -1,
        outPath: routed ? Uint8List(3) : Uint8List(0),
      ));
      await app.probe();
      expect(app.probeError, isNotNull);
      if (routed) {
        expect(link.floodScopes, isEmpty);
      } else {
        expect(link.floodScopes, [floodScopeKeyFor('sco'), null]);
      }
    });
  }
}
