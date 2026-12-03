import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_cycling/core/course.dart';
import 'package:indoor_cycling/core/route.dart';
import 'package:indoor_cycling/core/world_path.dart';
import 'package:latlong2/latlong.dart';
import 'package:vector_math/vector_math.dart';

void main() {
  // A flat kilometre, then 6 km at 6%, then flat: due east along the equator.
  final drag = WorldPath.of(courseById('long-drag-v1')!.route);

  test('lays the course out in metres east, up and north of the start', () {
    expect(drag.length, closeTo(7500, 1));
    expect(drag.at(0).length, closeTo(0, 1e-6));
    final top = drag.at(7000);
    expect(top.x, closeTo(7000, 5));
    expect(top.y, closeTo(360, 2));
    expect(top.z, closeTo(0, 1e-6));
    // Clamped to the ends.
    expect(drag.at(-50).x, closeTo(0, 1e-6));
    expect(drag.at(99999).x, closeTo(drag.length, 5));
  });

  test('heading east has south on your right', () {
    final h = drag.heading(3000);
    expect(h.x, closeTo(1, 1e-6));
    expect(h.y, 0);
    final r = WorldPath.rightOf(h);
    expect(r.z, closeTo(-1, 1e-6));
  });

  test('ground sits just under the road and rises away from it', () {
    final road = drag.near(3000, 0, 500);
    final p = drag.at(3000);
    final on = groundAt(p.x, p.z, road);
    expect(on.road, lessThanOrEqualTo(drag.step / 2)); // nearest sample
    expect(on.y, closeTo(drag.at(3000).y - roadDepth, 0.5));
    final far = groundAt(p.x, 400, road);
    expect(far.road, closeTo(400, 1));
    expect(far.y, greaterThanOrEqualTo(on.y - 1));
    expect(groundAt(0, 0, const []).y, -roadDepth);
  });

  test('trees are the same each build and keep off the road', () {
    final road = drag.near(3000, 0, 500);
    final a = treesAround(3000, 0, 300, road);
    final b = treesAround(3000, 0, 300, road);
    expect(a, isNotEmpty);
    expect(a, b);
    for (final t in a) {
      expect(groundAt(t.x, t.z, road).road, greaterThanOrEqualTo(12));
    }
  });

  group('MeterFollower', () {
    test('moves smoothly between readings and stays close', () {
      final f = MeterFollower();
      var shown = <double>[];
      // 10 m/s, read once a second, drawn at 60 fps.
      for (var s = 0; s < 5; s++) {
        f.update(s * 10.0, s.toDouble());
        for (var k = 1; k <= 60; k++) {
          shown.add(f.advance(1 / 60, s + k / 60));
        }
      }
      shown = shown.sublist(120); // once it knows the speed
      for (var i = 1; i < shown.length; i++) {
        final step = shown[i] - shown[i - 1];
        expect(step, inInclusiveRange(0, 0.5)); // no jumps or reversing
      }
      expect(shown.last, closeTo(50, 1));
    });

    test('jumps straight to a restart', () {
      final f = MeterFollower()
        ..update(500, 0)
        ..update(510, 1)
        ..update(0, 2);
      expect(f.advance(1 / 60, 2), closeTo(0, 1e-9));
    });

    test('first drawn after a wait, starts where the rider is now', () {
      // Readings came in while the world was loading, nothing drawn.
      final f = MeterFollower();
      for (var s = 0; s <= 8; s++) {
        f.update(s * 10.0, s.toDouble());
      }
      expect(f.advance(1 / 60, 8 + 1 / 60), closeTo(80, 0.5));
    });

    test('drawing again after a pause catches up, then stays smooth', () {
      final f = MeterFollower()..update(0, 0);
      f.advance(1 / 60, 1 / 60);
      // Not drawn for 8 s while readings continue at 10 m/s.
      for (var s = 1; s <= 8; s++) {
        f.update(s * 10.0, s.toDouble());
      }
      final back = f.advance(1 / 60, 8 + 1 / 60);
      expect(back, closeTo(80, 0.5));
      expect(f.advance(1 / 60, 8 + 2 / 60) - back, inInclusiveRange(0, 0.5));
    });
  });

  test('a long course keeps a bounded number of points', () {
    expect(WorldPath.of(courseById('coast-loop-v1')!.route).points.length,
        lessThanOrEqualTo(20001));
  });

  test('local metres map back to where the course is', () {
    final route = courseById('long-drag-v1')!.route;
    final p = drag.at(5000), ll = drag.latLngOf(p.x, p.z);
    final want = route.positionAt(5000);
    expect(ll.latitude, closeTo(want.latitude, 1e-6));
    expect(ll.longitude, closeTo(want.longitude, 1e-4)); // ~10 m
  });

  group('HeightGrid', () {
    // A plane rising 1 m per metre east, posts every 10 m from (0, 0).
    final plane = HeightGrid(
        0,
        0,
        10,
        11,
        Float64List.fromList([
          for (var r = 0; r < 11; r++)
            for (var c = 0; c < 11; c++) c * 10.0
        ]));

    test('reads between posts and clamps outside', () {
      expect(plane.at(25, 33), closeTo(25, 1e-9));
      expect(plane.at(-50, 50), 0);
      expect(plane.at(500, 50), 100);
    });

    test('fits a road lying on it, not one floating above', () {
      final on = [for (var x = 0.0; x <= 100; x += 10) Vector3(x, x, 50)];
      final above = [for (final p in on) p + Vector3(0, 200, 0)];
      expect(plane.fits(on), isTrue);
      expect(plane.fits(above), isFalse);
      expect(plane.fits([Vector3(900, 0, 900)]), isFalse); // none on the grid
    });

    test('ground is under the road beside it, and the terrain away from it',
        () {
      final road = [for (var x = 0.0; x <= 100; x += 10) Vector3(x, 0, 0)];
      expect(groundAt(50, 5, road, terrain: plane).y, -roadDepth);
      expect(groundAt(50, 90, road, terrain: plane).y, closeTo(50, 1e-9));
    });
  });

  group('legPose', () {
    final hip = Vector3(0.12, 0.92, -0.18), bracket = Vector3(0, 0.3, 0);

    test('keeps the leg its length with the foot on the pedal', () {
      for (var a = 0.0; a < 2 * math.pi; a += 0.3) {
        final leg = legPose(hip, bracket, 0.17, a, thigh: 0.43, shin: 0.43);
        expect((leg.knee - hip).length, closeTo(0.43, 1e-6));
        expect((leg.foot - leg.knee).length, closeTo(0.43, 1e-6));
        expect(leg.foot.x, hip.x);
        final pedal = leg.foot - bracket
          ..x = 0;
        expect(pedal.length, closeTo(0.17, 1e-6));
        expect(leg.knee.z, greaterThan(hip.z)); // bends forward
      }
    });

    test('the pedal is at the top at 0 and forward at a quarter turn', () {
      final top = legPose(hip, bracket, 0.17, 0, thigh: 0.43, shin: 0.43);
      expect(top.foot.y, closeTo(0.47, 1e-6));
      final fwd =
          legPose(hip, bracket, 0.17, math.pi / 2, thigh: 0.43, shin: 0.43);
      expect(fwd.foot.z, closeTo(0.17, 1e-6));
    });
  });

  test('MeterFollower reports the speed between readings', () {
    final f = MeterFollower()
      ..update(0, 0)
      ..update(10, 1)
      ..update(22, 2);
    expect(f.speed, closeTo(12, 1e-9));
  });

  group('retraced road', () {
    test('the way back of an out-and-back is the road already there', () {
      final a = LatLng(45, 7), b = LatLng(45.01, 7); // ~1.1 km north
      final path = WorldPath.of(SavedRoute('Out and back', [a, b], [a, b, a]));
      final half = path.points.length ~/ 2;
      expect(path.retraced.sublist(0, half), everyElement(isFalse));
      // Past the turn (a sample or two to come round), all of it.
      expect(path.retraced.sublist(half + 2), everyElement(isTrue));
    });

    test('a road that never comes back is all drawn', () {
      expect(
          retracedPoints([for (var i = 0; i < 100; i++) Vector3(i * 10, 0, 0)]),
          everyElement(isFalse));
    });

    test('a bridge over the road is its own road', () {
      final under = [for (var x = 0.0; x <= 200; x += 10) Vector3(x, 0, 0)];
      final over = [for (var x = 200.0; x >= 0; x -= 10) Vector3(x, 8, 2)];
      expect(retracedPoints([...under, ...over]), everyElement(isFalse));
      final back = [for (var x = 200.0; x >= 0; x -= 10) Vector3(x, 1, 2)];
      expect(retracedPoints([...under, ...back]).skip(under.length + 1),
          everyElement(isTrue));
    });
  });
}
