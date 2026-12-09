import 'dart:convert';
import 'dart:typed_data';

import 'package:device_link/device_link.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_protocol/mesh_protocol.dart';

import 'package:meshcore_repeater_manager/app_state.dart';

/// Companion + repeater for the route recovery: the companion's saved route
/// is stale until the app clears it; after the flood sign-in the companion
/// reports the route it learned from the reply.
class _Companion {
  _Companion(this.stale, this.learned);

  Contact stale;
  final Contact learned;

  /// The app cleared the saved route (a contact path write with no route).
  bool get cleared => link.contactPathWrites.any((w) => w.encodedPathLen < 0);
  final FakeDeviceLink link = FakeDeviceLink(snr: 6.0, rssi: -70);
  String? _pendingReply;

  Contact get current => cleared ? learned : stale;

  Future<void> boot() async {
    await link.connect();
    link.frameHandler = (frame) {
      if (frame.isEmpty) return;
      switch (frame[0]) {
        case cmdAppStart:
          _pushSelfInfo();
        case cmdGetContacts:
          _pushContacts();
        case cmdSendLogin:
          _pushLogin();
        case cmdSendTxtMsg:
          _pendingReply = 'running=v1.19.0 sha=0000000000000000 '
              'state=idle size=0 off=0 err=0';
          link.simulatePush(Uint8List.fromList([pushCodeMsgWaiting]));
        case cmdSyncNextMessage:
          _pushNextMessage();
      }
    };
  }

  void _pushSelfInfo() {
    final w = BufferWriter()
      ..writeByte(respCodeSelfInfo)
      ..writeByte(advTypeChat)
      ..writeByte(20)
      ..writeByte(22)
      ..writeBytes(Uint8List(32))
      ..writeInt32Le(0)
      ..writeInt32Le(0)
      ..writeByte(0)
      ..writeByte(0)
      ..writeByte(0)
      ..writeByte(0)
      ..writeUInt32Le(869618)
      ..writeUInt32Le(62500)
      ..writeByte(8)
      ..writeByte(8)
      ..writeCString('test-companion', 32);
    link.simulatePush(w.toBytes());
  }

  void _pushContacts() {
    link.simulatePush(Uint8List.fromList([respCodeContactsStart, 1, 0, 0, 0]));
    link.simulatePush(Uint8List.fromList(
        [respCodeContact, ...current.toCompanionFrameBody()]));
    link.simulatePush(Uint8List.fromList([respCodeEndOfContacts, 0, 0, 0, 0]));
  }

  void _pushLogin() {
    // A direct sign-in on the stale route never gets its reply back.
    if (!cleared) return;
    link.simulatePush(Uint8List.fromList([
      pushCodeLoginSuccess,
      1,
      ...stale.publicKey.sublist(0, 6),
      0,
      0,
      0,
      0,
      7,
      14,
    ]));
  }

  void _pushNextMessage() {
    final reply = _pendingReply;
    _pendingReply = null;
    if (reply == null) {
      link.simulatePush(Uint8List.fromList([respCodeNoMoreMessages]));
      return;
    }
    final w = BufferWriter()
      ..writeByte(respCodeContactMsgRecvV3)
      ..writeByte(6)
      ..writeByte(0)
      ..writeByte(0)
      ..writeBytes(stale.publicKey.sublist(0, 6))
      ..writeByte(0xFF)
      ..writeByte(txtTypeCliData)
      ..writeUInt32Le(1700000000)
      ..writeBytes([...utf8.encode(reply), 0]);
    link.simulatePush(w.toBytes());
  }
}

Contact _node({required int hops, required int firstHop}) => Contact(
      publicKey: Uint8List.fromList(List.generate(32, (i) => 0x05 + i)),
      name: 'Hill repeater',
      advType: advTypeRepeater,
      outPathLen: PathUtils.encodePathLen(3, hops),
      outPath: Uint8List.fromList([
        for (var i = 0; i < hops; i++) ...[firstHop, 0xF1, 0xFE]
      ]),
    );

void main() {
  test('finding a new route clears the stale one and adopts the learned route',
      () async {
    final companion = _Companion(
      _node(hops: 1, firstHop: 0xC8), // via a relay that has gone
      _node(hops: 1, firstHop: 0x02), // the route the flood sign-in found
    );
    await companion.boot();
    final app = AppState()..tcpLinkFactory = (_, __) => companion.link;
    await app.connectTcp(host: 'companion', port: 5000);
    app.selectTarget(app.contacts.single);
    expect(app.target!.outPath.first, 0xC8);

    await app.findNewRoute();

    expect(companion.cleared, isTrue);
    expect(app.findingRoute, isFalse);
    expect(app.nodeStatus, isNotNull, reason: 'the flood sign-in succeeded');
    expect(app.target!.hasDirectRoute, isTrue);
    expect(app.target!.outPath.first, 0x02);
  });

  test('with a flood scope set, the route search floods inside the region',
      () async {
    final companion = _Companion(
      _node(hops: 1, firstHop: 0xC8),
      _node(hops: 1, firstHop: 0x02),
    );
    await companion.boot();
    final app = AppState()..tcpLinkFactory = (_, __) => companion.link;
    await app.connectTcp(host: 'companion', port: 5000);
    await app.setFloodScope('sco');
    app.selectTarget(app.contacts.single);

    await app.findNewRoute();

    expect(app.nodeStatus, isNotNull);
    expect(companion.link.floodScopes, [floodScopeKeyFor('sco'), null]);
    expect(app.target!.outPath.first, 0x02);
  });
}
