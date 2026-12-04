import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_cycling/core/elevation.dart';
import 'package:indoor_cycling/core/plan.dart';
import 'package:indoor_cycling/core/ride_recording.dart';
import 'package:indoor_cycling/core/route.dart';
import 'package:indoor_cycling/core/tour.dart';
import 'package:indoor_cycling/ui/ride_session.dart';
import 'package:latlong2/latlong.dart';

SavedRoute stage(double lat0, {ElevationProfile? ele}) => SavedRoute(
    's',
    [LatLng(lat0, 0), LatLng(lat0 + 0.01, 0)],
    [LatLng(lat0, 0), LatLng(lat0 + 0.01, 0)],
    elevation: ele);

// A steady 5% climb over the first stage's ~1.1 km.
final climb = ElevationProfile.fromSamples(
    [for (var i = 0; i <= 22; i++) i * 50.0],
    [for (var i = 0; i <= 22; i++) i * 2.5]);

void main() {
  group('tickPlan', () {
    final steps = const Plan('p', [
      PlanBlock([PlanStep(10, 150)]),
      PlanBlock([PlanStep(10, 200)]),
    ]).expand();
    PlanRun run() => PlanRun('p', steps, 100, 0);

    test('sends a step once, and again after being told it was not applied',
        () {
      var t = tickPlan(run(), recorderSeconds: 103, recording: true);
      expect(t.send, 150);
      expect(t.next!.elapsed, 3);
      t = tickPlan(run(), recorderSeconds: 104, recording: true, applied: 150);
      expect(t.send, isNull);
      t = tickPlan(run(), recorderSeconds: 112, recording: true, applied: 150);
      expect(t.send, 200);
    });

    test('sends nothing while paused', () {
      expect(tickPlan(run(), recorderSeconds: 103, recording: false).send,
          isNull);
    });

    test('lap power averages only the current step', () {
      final samples = [
        for (var t = 100; t < 115; t++)
          RideSample(t: t.toDouble(), power: t < 110 ? 150 : 210),
      ];
      expect(lapPower(PlanRun('p', steps, 100, 5), samples.sublist(0, 6)), 150);
      expect(lapPower(PlanRun('p', steps, 100, 14), samples), 210); // step 2 from t=110
      expect(lapPower(PlanRun('p', steps, 100, 25), samples), isNull);
    });

    test('ends after the last step', () {
      expect(tickPlan(run(), recorderSeconds: 125, recording: true).next,
          isNull);
    });

    test('a nudge offset moves every step and carries on', () {
      final r = PlanRun('p', steps, 100, 0, nudges: const [(0, 20)]);
      var t = tickPlan(r, recorderSeconds: 103, recording: true);
      expect(t.send, 170);
      t = tickPlan(t.next!, recorderSeconds: 112, recording: true, applied: 170);
      expect(t.send, 220);
      expect(t.next!.offset, 20);
    });

    test('nudged targets stay within what the trainer takes', () {
      expect(PlanRun('p', steps, 0, 0, nudges: const [(0, -500)]).targetAt(3),
          0);
      expect(PlanRun('p', steps, 0, 0, nudges: const [(0, 2000)]).targetAt(3),
          1500);
    });

    test('easing off past 0 W never makes a later step harder', () {
      const hard = [PlanStep(10, 300), PlanStep(10, 100), PlanStep(10, 300)];
      var r = PlanRun('p', hard, 0, 2).nudged(-200);
      r = PlanRun('p', hard, 0, 12, nudges: r.nudges).nudged(-5);
      expect(r.targetAt(12), 0);
      expect(r.targetAt(25), 95); // 300 - 205, not 200
    });

    test('the chart keeps past targets and nudges from when they were made',
        () {
      // Nudged +20 at 5 s into the 150 W step, -200 at 15 s into the 200 W.
      final r = PlanRun('p', steps, 100, 15,
          nudges: const [(5, 20), (15, -200)]);
      expect(r.outline(), [
        (100.0, 150.0), (105.0, 150.0), // before any nudge
        (105.0, 170.0), (110.0, 170.0),
        (110.0, 220.0), (115.0, 220.0),
        (115.0, 0.0), (120.0, 0.0), // clamped at 0 W
      ]);
    });

    test('a ramp through 0 W bends where it reaches it', () {
      final r = PlanRun('p', const [PlanStep(10, 0, 100)], 0, 0,
          nudges: const [(0, -50)]);
      expect(r.outline(), [(0.0, 0.0), (5.0, 0.0), (10.0, 50.0)]);
    });

    test('a free step is a road, so its gears come back after a reconnect',
        () {
      const free = [PlanStep(10, 50, 50, true), PlanStep(10, 200)];
      expect(RideSessionState(plan: PlanRun('p', free, 0, 3)).road, isTrue);
      expect(RideSessionState(plan: PlanRun('p', free, 0, 13)).road, isFalse);
    });

    test('a free step sends no target', () {
      const free = [PlanStep(10, 50, 50, true), PlanStep(10, 200)];
      final r = PlanRun('p', free, 100, 0);
      var t = tickPlan(r, recorderSeconds: 103, recording: true);
      expect(t.next!.free, isTrue);
      expect(t.send, isNull);
      t = tickPlan(t.next!, recorderSeconds: 112, recording: true);
      expect(t.send, 200);
    });

    test('a free step survives storage', () {
      final p = Plan.fromJson(const Plan('p', [
        PlanBlock([PlanStep(60, 50, 50, true)])
      ]).toJson())!;
      expect(p.expand().single.free, isTrue);
    });
  });

  group('tickRoute', () {
    test('does nothing while paused', () {
      final r = RouteRun(stage(0, ele: climb), 0, simulate: true);
      expect(tickRoute(r, rideMeters: 100, recording: false, doneUpTo: 0),
          isNull);
    });

    test('a simulated route follows its grade, and is flat past the end', () {
      final r = RouteRun(stage(0, ele: climb), 0, simulate: true);
      final mid = tickRoute(r, rideMeters: 500, recording: true, doneUpTo: 0)!;
      expect(mid.grade, closeTo(5, 0.3));
      final end = tickRoute(r, rideMeters: 99999, recording: true, doneUpTo: 0)!;
      expect(end.grade, 0);
      expect(end.meters, r.course.lengthMeters);
    });

    test('an ERG route has no grade; riding starts at its origin', () {
      final r = RouteRun(stage(0, ele: climb), 400);
      final t = tickRoute(r, rideMeters: 500, recording: true, doneUpTo: 0)!;
      expect(t.grade, isNull);
      expect(t.meters, 100);
    });

    test('a tour reports each stage passed once', () {
      final tour = Tour('t', 'T', [stage(0), stage(0.01), stage(0.02)]);
      final r = RouteRun(tour, 0);
      final s1 = tout(r, tour.stageStart(1) + 10, 0);
      expect(s1.completed, [0]);
      expect(s1.doneUpTo, 1);
      final again = tout(r, tour.stageStart(1) + 20, s1.doneUpTo);
      expect(again.completed, isEmpty);
      final finish = tout(r, 99999, again.doneUpTo);
      expect(finish.completed, [1, 2]);
      expect(finish.prefetch, same(tour));
    });
  });
}

RouteTick tout(RouteRun r, double m, int done) =>
    tickRoute(r, rideMeters: m, recording: true, doneUpTo: done)!;
