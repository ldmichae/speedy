import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_cycling/core/elevation.dart';
import 'package:indoor_cycling/core/ground_stream.dart';
import 'package:indoor_cycling/core/land_cover.dart';
import 'package:indoor_cycling/core/route.dart';
import 'package:indoor_cycling/core/world_build.dart';
import 'package:indoor_cycling/core/world_path.dart';
import 'package:latlong2/latlong.dart';
import 'package:vector_math/vector_math.dart';

void main() {
  // ~3.3 km north on flat land 100 m up.
  final path = WorldPath.of(SavedRoute(
      'flat',
      const [LatLng(45, 7), LatLng(45.03, 7)],
      const [LatLng(45, 7), LatLng(45.03, 7)],
      elevation: ElevationProfile.fromSamples([0, 3400], [100, 100])));

  late List<GroundArgs> planned;
  late List<bool> scenery;

  GroundStream make({
    Future<List<double>> Function(List<LatLng>)? heights,
    Future<LandCover> Function(double, double, double, double)? cover,
  }) {
    planned = [];
    scenery = [];
    return GroundStream(
      heights: heights,
      cover: cover,
      plan: (a) async {
        planned.add(a);
        return planGround(a);
      },
      onGround: (_, __, ___) {},
      onScenery: scenery.add,
    );
  }

  Future<List<double>> level(List<LatLng> p) async => [for (final _ in p) 100];
  Future<LandCover> empty(double s, double w, double n, double e) async =>
      LandCover.empty;

  test('real ground goes down at once, then again with its scenery', () async {
    make(heights: level, cover: empty).start(path, path.at(0));
    await pumpEventQueue();
    expect([for (final a in planned) (a.terrain != null, a.cover != null)],
        [(true, false), (true, true)]);
    expect(scenery, [true, false]);
  });

  test('no heights, failed heights, or heights off the road: made-up ground',
      () async {
    final sources = <Future<List<double>> Function(List<LatLng>)?>[
      null,
      (_) async => throw Exception('offline'),
      (p) async => [for (final _ in p) 5000], // not this road's ground
    ];
    for (final heights in sources) {
      make(heights: heights, cover: empty).start(path, path.at(0));
      await pumpEventQueue();
      expect(planned.single.terrain, isNull);
      expect(scenery, isEmpty); // no land cover without a real place
    }
  });

  test('land cover that cannot be had leaves the first ground alone',
      () async {
    make(heights: level, cover: (_, __, ___, ____) async => throw 'busy')
        .start(path, path.at(0));
    await pumpEventQueue();
    expect(planned.length, 1);
    expect(scenery, [true, false]);
  });

  test('ground overtaken by a stop is dropped', () async {
    final heights = Completer<List<double>>();
    var handed = 0;
    final s = GroundStream(
      heights: (_) => heights.future,
      cover: empty,
      plan: (a) async => planGround(a),
      onGround: (_, __, ___) => handed++,
      onScenery: (_) {},
    )..start(path, path.at(0));
    s.stop();
    heights.complete([for (var i = 0; i < groundPosts * groundPosts; i++) 100]);
    await pumpEventQueue();
    expect(handed, 0);
  });

  test('a new square only once the rider is well away from the middle',
      () async {
    final s = make()..start(path, path.at(0));
    await pumpEventQueue();
    expect(planned.length, 1);
    s.follow(path.at(250));
    await pumpEventQueue();
    expect(planned.length, 1);
    s.follow(path.at(400));
    await pumpEventQueue();
    expect(planned.length, 2);
    expect(planned.last.cz, isNot(planned.first.cz));
    expect(Vector2(planned.last.cx, planned.last.cz).length,
        greaterThan(regroundAfter));
  });
}
