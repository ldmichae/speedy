import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_cycling/core/ride_export.dart';
import 'package:indoor_cycling/ui/credits.dart';
import 'package:indoor_cycling/ui/plan_controller.dart';
import 'package:indoor_cycling/ui/preferences_screen.dart';
import 'package:indoor_cycling/ui/recorder_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/stored_prefs.dart';

Future<ProviderContainer> openPreferences(WidgetTester tester) async {
  final container = ProviderContainer(overrides: [await storedPrefs()]);
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: const MaterialApp(
      home: PreferencesScreen(),
    ),
  ));
  await tester.pumpAndSettle();
  return container;
}

void main() {
  creditsTests();
  testWidgets('choosing a save format updates and stores it', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = await openPreferences(tester);
    expect(container.read(rideFormatProvider), RideFormat.fit);

    await tester.ensureVisible(find.text('CSV'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CSV'));
    await tester.pumpAndSettle();

    expect(container.read(rideFormatProvider), RideFormat.csv);
    expect((await SharedPreferences.getInstance()).getString('rideFormat'),
        'csv');
  });

  testWidgets('typing an FTP stores what was typed', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = await openPreferences(tester);

    await tester.ensureVisible(find.byKey(const Key('ftp')));
    await tester.enterText(find.byKey(const Key('ftp')), '250');
    await tester.pump();

    expect(container.read(ftpProvider), 250);
    expect((await SharedPreferences.getInstance()).getInt('ftp'), 250);
  });

  testWidgets('a stored format is shown as selected', (tester) async {
    final container = ProviderContainer(
        overrides: [await storedPrefs({'rideFormat': 'csv'})]);
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: PreferencesScreen()),
    ));

    final button = tester.widget<SegmentedButton<RideFormat>>(
        find.byType(SegmentedButton<RideFormat>));
    expect(button.selected, {RideFormat.csv});
  });
}

void creditsTests() {
  testWidgets('credits link to their sources, starting with OSM copyright', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final opened = <Uri>[];
    final container = ProviderContainer(overrides: [
      urlOpenerProvider.overrideWithValue((u) async {
        opened.add(u);
        return true;
      }),
    ]);
    addTearDown(container.dispose);
    tester.view.physicalSize = const Size(700, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: PreferencesScreen()),
    ));

    expect(find.text('Credits'), findsOneWidget);
    await tester.ensureVisible(find.text('© OpenStreetMap contributors'));
    await tester.tap(find.text('© OpenStreetMap contributors'));
    await tester.pump();
    expect(opened.single.toString(), 'https://www.openstreetmap.org/copyright');

    for (final c in credits) {
      expect(Uri.parse(c.url).scheme, 'https');
    }
    expect(credits.map((c) => c.name), containsAll(['FOSSGIS OSRM', 'Open-Meteo']));
  });

  testWidgets('a link that cannot open says so', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer(overrides: [
      urlOpenerProvider.overrideWithValue((u) async => false),
    ]);
    addTearDown(container.dispose);
    tester.view.physicalSize = const Size(700, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: PreferencesScreen()),
    ));
    await tester.ensureVisible(find.text('Open-Meteo'));
    await tester.tap(find.text('Open-Meteo'));
    await tester.pump();
    expect(find.textContaining('Could not open'), findsOneWidget);
  });
}
