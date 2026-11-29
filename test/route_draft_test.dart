import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_cycling/core/elevation.dart';
import 'package:indoor_cycling/core/route.dart';
import 'package:indoor_cycling/core/route_draft.dart';
import 'package:indoor_cycling/core/route_service.dart';
import 'package:latlong2/latlong.dart';

/// Records what it was asked to snap; answers a straight line, or waits on
/// [hold] when set.
class _Snapper implements RouteSnapper {
  final asked = <(LatLng, LatLng, RoadProfile)>[];
  Completer<void>? hold;
  @override
  Future<List<LatLng>> snap(LatLng a, LatLng b,
      {RoadProfile profile = RoadProfile.car}) async {
    asked.add((a, b, profile));
    await hold?.future;
    return [a, LatLng((a.latitude + b.latitude) / 2, a.longitude), b];
  }
}

void main() {
  late _Snapper snapper;
  setUp(() => snapper = _Snapper());

  // A loop as a GPX import leaves it: only its ends are waypoints.
  final loop = [
    for (var i = 0; i <= 40; i++)
      LatLng(45 + 0.01 * (i <= 20 ? i : 40 - i) / 20,
          7 + 0.01 * (i < 20 ? 1 : 0) * (i % 3) / 2)
  ];
  final hills = ElevationProfile.fromSamples([0, 100], [10, 20]);
  final gpx = SavedRoute('gpx', [loop.first, loop.last], loop, elevation: hills);

  test('unchanged, an edited route comes back as saved', () {
    final r = RouteDraft(snapper, initial: gpx).toRoute('gpx');
    expect(r.path, same(gpx.path));
    expect(r.elevation, same(hills));
    expect(snapper.asked, isEmpty); // nothing re-routed
  });

  test('adding a point to an imported track keeps the track', () async {
    final d = RouteDraft(snapper, initial: gpx);
    await d.add(const LatLng(45.02, 7));
    final r = d.toRoute('gpx');
    expect(pathLength(r.path),
        closeTo(pathLength(loop) + pathLength([loop.last, const LatLng(45.02, 7)]), 5));
    expect(r.elevation, isNull); // the route changed
    expect(snapper.asked, hasLength(1)); // only the new stretch
  });

  test('a drawn route keeps its legs; undo cuts at the last waypoint',
      () async {
    const a = LatLng(45, 7), b = LatLng(45.01, 7), c = LatLng(45.02, 7);
    final drawn = SavedRoute('d', const [a, b, c],
        const [a, LatLng(45.005, 7.001), b, LatLng(45.015, 7.001), c]);
    final d = RouteDraft(snapper, initial: drawn);
    expect(d.path, drawn.path);
    d.undo();
    expect(d.points, const [a, b]);
    expect(d.path, const [a, LatLng(45.005, 7.001), b]);
    expect(snapper.asked, isEmpty);
  });

  test('the road profile goes only to points added now', () async {
    final d = RouteDraft(snapper);
    await d.add(const LatLng(45, 7), profile: RoadProfile.bike);
    await d.add(const LatLng(45.01, 7), profile: RoadProfile.bike);
    expect(snapper.asked.single.$3, RoadProfile.bike);
    expect(d.complete, isTrue);
  });

  test('a stretch undone while snapping is dropped', () async {
    final d = RouteDraft(snapper, startAt: const LatLng(45, 7));
    snapper.hold = Completer();
    final added = d.add(const LatLng(45.01, 7));
    expect(d.loading, isTrue);
    expect(d.complete, isFalse);
    d.undo();
    snapper.hold!.complete();
    await added;
    expect(d.points, const [LatLng(45, 7)]);
    expect(d.path, isEmpty);
  });
}
