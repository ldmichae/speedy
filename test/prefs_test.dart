import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_cycling/core/prefs.dart';
import 'package:indoor_cycling/core/ride_export.dart';
import 'package:indoor_cycling/ui/recorder_controller.dart';
import 'package:indoor_cycling/ui/ride_chart.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/stored_prefs.dart';

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  Future<ProviderContainer> container([Map<String, Object> values = const {}]) async {
    final c = ProviderContainer(overrides: [await storedPrefs(values)]);
    addTearDown(c.dispose);
    return c;
  }

  test('stored preferences are there from the first read', () async {
    final c = await container({
      'rideFormat': 'csv',
      'chartMetrics': ['speed', 'heartRate'],
      'chartWindowSeconds': 300,
    });
    expect(c.read(rideFormatProvider), RideFormat.csv);
    final s = c.read(chartSettingsProvider);
    expect(s.visible, {RideMetric.speed, RideMetric.heartRate});
    expect(s.window, const Duration(minutes: 5));
  });

  test('changes are persisted, including hiding every metric', () async {
    final c = await container();
    final n = c.read(chartSettingsProvider.notifier);
    for (final m in [...c.read(chartSettingsProvider).visible]) {
      n.toggle(m);
    }
    n.setWindow(const Duration(minutes: 10));
    await settle();

    final p = await SharedPreferences.getInstance();
    expect(p.getStringList('chartMetrics'), isEmpty);
    expect(p.getInt('chartWindowSeconds'), 600);

    final again =
        ProviderContainer(overrides: [prefsProvider.overrideWithValue(p)]);
    addTearDown(again.dispose);
    expect(again.read(chartSettingsProvider).visible, isEmpty);
  });

  test('unknown stored values fall back to defaults', () async {
    final c = await container({'rideFormat': 'gpx'});
    expect(c.read(rideFormatProvider), RideFormat.fit);
  });

  test('without storage, settings keep their defaults', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    c.read(rideFormatProvider.notifier).set(RideFormat.csv);
    expect(c.read(rideFormatProvider), RideFormat.csv);
  });
}
