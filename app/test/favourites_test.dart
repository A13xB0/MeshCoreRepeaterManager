import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meshcore_repeater_manager/app_state.dart';
import 'package:meshcore_repeater_manager/screens/target_screen.dart';

import 'support.dart';

void main() {
  testWidgets('starring a repeater lists it first', (tester) async {
    final app = AppState();
    app.contacts = [
      contact('alpha'),
      contact('bravo', key: keyOf(2)),
      contact('charlie', key: keyOf(3)),
    ];
    await tester.pumpWidget(wrap(app, const TargetScreen()));
    await tester.pump();

    List<String> order() => tester
        .widgetList<ListTile>(find.byType(ListTile))
        .map((t) => (t.title as Text).data!)
        .toList();
    expect(order(), ['alpha', 'bravo', 'charlie']);

    await tester.tap(find.descendant(
        of: find.widgetWithText(ListTile, 'charlie'),
        matching: find.byIcon(Icons.star_border)));
    await tester.pump();

    expect(order(), ['charlie', 'alpha', 'bravo']);
    expect(
        find.descendant(
            of: find.widgetWithText(ListTile, 'charlie'),
            matching: find.byIcon(Icons.star)),
        findsOneWidget);

    // Unstarring puts it back in place.
    await tester.tap(find.byIcon(Icons.star));
    await tester.pump();
    expect(order(), ['alpha', 'bravo', 'charlie']);
  });

  test('favourites persist alongside the offline setting', () async {
    final support = await Directory.systemTemp.createTemp('favourites');
    addTearDown(() => support.delete(recursive: true));
    final app = AppState()..applicationSupportDirectory = () async => support;
    await app.initServices();
    final hill = contact('hill', key: keyOf(7));
    await app.toggleFavourite(hill);
    await app.setOfflineMode(true);

    final again = AppState()..applicationSupportDirectory = () async => support;
    await again.initServices();
    expect(again.isFavourite(hill), isTrue);
    expect(again.offlineMode, isTrue);
  });
}

List<int> keyOf(int seed) =>
    List<int>.generate(32, (i) => (seed * 31 + i) & 0xFF);
