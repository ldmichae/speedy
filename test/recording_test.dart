import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_cycling/core/ride_export.dart';
import 'package:indoor_cycling/core/ride_recording.dart';
import 'package:indoor_cycling/core/ride_stats.dart';
import 'package:indoor_cycling/core/units.dart';
import 'package:indoor_cycling/ui/recorder_controller.dart';
import 'package:indoor_cycling/ui/ride_chart.dart';

void main() {
  test('ridesToCsv leaves missing values blank', () {
    final csv = ridesToCsv(const [
      RideSample(t: 1, target: 150, power: 148, smoothedPower: 147.5, cadence: 90),
      RideSample(t: 2, target: 150),
    ]);
    final lines = csv.trim().split('\n');
    expect(lines[0], startsWith('time_s,target_w'));
    expect(lines[1], '1.0,150,148,147.5,90.0,,');
    expect(lines[2], '2.0,150,,,,,');
  });

  test('ridesToFit carries distance on records, a lap and the session', () {
    // 36 km/h = 10 m/s: 10 m, then 20 m more; the paused-speed sample adds none.
    const samples = [
      RideSample(t: 0, speed: 36, power: 200),
      RideSample(t: 1, speed: 36, power: 200),
      RideSample(t: 3, speed: 36, power: 200),
      RideSample(t: 4, power: 200),
    ];
    final msgs = _readFit(ridesToFit(samples, DateTime.utc(2026, 1, 1)));
    List<Map<int, int>> of(int msg) =>
        [for (final (m, f) in msgs) if (m == msg) f];

    expect([for (final r in of(20)) r[5]], [0, 1000, 3000, 3000]); // cm
    final lap = of(19).single;
    expect(lap[9], 3000);
    expect(lap[7], 4000); // elapsed ms
    final session = of(18).single;
    expect(session[9], RideStats.of(samples).distanceMeters * 100);
    expect((session[25], session[26]), (0, 1)); // its one lap
    expect(of(34), hasLength(1)); // activity
    // Lap before session before activity, as importers expect.
    final order = [for (final (m, _) in msgs) m].where((m) => m != 20).toList();
    expect(order, [0, 19, 18, 34]);
  });

  test('ridesToFit has a valid header, size and CRC', () {
    final fit = ridesToFit(const [
      RideSample(t: 0, power: 150, cadence: 90, speed: 30, heartRate: 140),
      RideSample(t: 1, power: 152),
    ], DateTime.utc(2026, 1, 1));
    final d = ByteData.sublistView(fit);
    expect(fit[0], 14);
    expect(String.fromCharCodes(fit.sublist(8, 12)), '.FIT');
    expect(d.getUint32(4, Endian.little), fit.length - 14 - 2);
    // Running the CRC over the whole file including its own CRC yields 0.
    int crc = 0;
    const t = [
      0x0000, 0xCC01, 0xD801, 0x1400, 0xF001, 0x3C00, 0x2800, 0xE401,
      0xA001, 0x6C00, 0x7800, 0xB401, 0x5000, 0x9C01, 0x8801, 0x4400,
    ];
    for (final b in fit) {
      crc = ((crc >> 4) & 0x0FFF) ^ t[crc & 0xF] ^ t[b & 0xF];
      crc = ((crc >> 4) & 0x0FFF) ^ t[crc & 0xF] ^ t[(b >> 4) & 0xF];
    }
    expect(crc, 0);
  });

  group('Recording', () {
    const input = SampleInput(target: 150);
    Duration s(int n) => Duration(seconds: n);

    test('start records a first sample at t=0', () {
      final r = Recording()..start(s(100), DateTime.utc(2026), input);
      expect(r.status, RecStatus.recording);
      expect(r.samples.single.t, 0);
      expect(r.samples.single.target, 150);
    });

    test('paused time is not counted and paused ticks are ignored', () {
      final r = Recording()..start(s(100), DateTime.utc(2026), input);
      r.add(s(101), input);
      r.add(s(102), input);
      r.pause(s(102));
      r.add(s(110), input); // late timer tick while paused
      expect(r.samples, hasLength(3));
      expect(r.elapsed(s(120)), s(2));

      r.resume(s(130));
      r.add(s(131), input);
      expect(r.samples.last.t, 3);
      expect(r.elapsed(s(135)), s(7));
    });

    test('pause, resume and start are no-ops in the wrong state', () {
      final r = Recording()
        ..pause(s(1))
        ..resume(s(2));
      expect(r.status, RecStatus.idle);
      r.start(s(3), DateTime.utc(2026), input);
      r.start(s(9), DateTime.utc(2027), input); // already running
      expect(r.samples, hasLength(1));
      expect(r.startedAt, DateTime.utc(2026));
    });

    test('reset returns to idle with no samples', () {
      final r = Recording()..start(s(0), DateTime.utc(2026), input);
      r.reset();
      expect(r.status, RecStatus.idle);
      expect(r.samples, isEmpty);
      expect(r.elapsed(s(50)), Duration.zero);
    });
  });

  test('recorder notifier wires start/pause/resume/discard', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final c = container.read(recorderProvider.notifier);
    RecStatus status() => container.read(recorderProvider).status;

    c.start();
    expect(status(), RecStatus.recording);
    c.pause();
    expect(status(), RecStatus.paused);
    c.resume();
    expect(status(), RecStatus.recording);
    c.discard();
    expect(status(), RecStatus.idle);
    expect(container.read(recorderProvider).samples, isEmpty);
  });

  testWidgets('chart paints with data, gaps and every metric on', (tester) async {
    final samples = [
      for (var i = 0; i < 120; i++)
        RideSample(
          t: i.toDouble(),
          target: i < 60 ? 150 : 200,
          power: i % 17 == 0 ? null : 140 + i % 30,
          smoothedPower: 150,
          cadence: 85,
          speed: 30,
          heartRate: 140,
        ),
    ];
    for (final settings in [
      ChartSettings(visible: RideMetric.values.toSet()),
      const ChartSettings(window: Duration(minutes: 1)),
      const ChartSettings(visible: {}),
    ]) {
      await tester.pumpWidget(MaterialApp(
        home: SizedBox(
            width: 600,
            height: 300,
            child: RideChart(samples: samples, settings: settings)),
      ));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('chart paints with imperial speed', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: SizedBox(
        width: 600,
        height: 300,
        child: RideChart(
          samples: [
            for (var i = 0; i < 60; i++) RideSample(t: i.toDouble(), speed: 36, power: 200),
          ],
          settings: const ChartSettings(
              visible: {RideMetric.speed, RideMetric.power}),
          units: UnitSystem.imperial,
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
  });
}

/// The messages in a FIT file, as (global message number, field → value),
/// read back through its own definitions, so a wrong size or field number
/// shows up.
List<(int, Map<int, int>)> _readFit(Uint8List fit) {
  final d = ByteData.sublistView(fit);
  final defs = <int, (int, List<(int, int)>)>{};
  final out = <(int, Map<int, int>)>[];
  var i = fit[0];
  final end = i + d.getUint32(4, Endian.little);
  while (i < end) {
    final h = fit[i++];
    if (h & 0x40 != 0) {
      final msg = d.getUint16(i + 2, Endian.little);
      final n = fit[i + 4];
      i += 5;
      defs[h & 0xF] = (msg, [
        for (var k = 0; k < n; k++) (fit[i + 3 * k], fit[i + 3 * k + 1])
      ]);
      i += 3 * n;
    } else {
      final (msg, fields) = defs[h & 0xF]!;
      final values = <int, int>{};
      for (final (num, size) in fields) {
        values[num] = switch (size) {
          1 => fit[i],
          2 => d.getUint16(i, Endian.little),
          _ => d.getUint32(i, Endian.little),
        };
        i += size;
      }
      out.add((msg, values));
    }
  }
  return out;
}
