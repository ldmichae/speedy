import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_cycling/core/course_scene.dart';
import 'package:indoor_cycling/core/route.dart';
import 'package:indoor_cycling/core/world_build.dart';
import 'package:latlong2/latlong.dart';
import 'package:vector_math/vector_math.dart';

void main() {
  SavedRoute course(String name) => SavedRoute(
      name, const [LatLng(0, 0), LatLng(0.01, 0)], const [LatLng(0, 0), LatLng(0.01, 0)]);

  test('a build is laid once per course and heights, and a newer one wins', () {
    final b = SceneBuilds(), a = course('A'), c = course('C');
    final first = b.next(a, heights: false)!;
    expect(b.next(a, heights: false), isNull); // still fits: no rebuild
    final withHeights = b.next(a, heights: true)!; // heights arrived
    expect(b.current(first), isFalse); // the flat build, finishing late, is dropped
    expect(b.current(withHeights), isTrue);
    final other = b.next(c, heights: true)!;
    expect(b.current(withHeights), isFalse);
    expect(b.current(other), isTrue);
    expect(b.next(a, heights: true), isNotNull); // back to A: built again
  });

  test('road shows where either end has ground under it', () {
    final edge = groundHalf - 1;
    expect(onGround(Vector3(0, 0, 0), Vector3(10, 0, 0), 0, 0), isTrue);
    expect(onGround(Vector3(edge, 0, 0), Vector3(groundHalf + 50, 0, 0), 0, 0),
        isTrue); // runs off the edge
    expect(onGround(Vector3(groundHalf + 1, 0, 0), Vector3(groundHalf + 50, 0, 0), 0, 0),
        isFalse);
    expect(onGround(Vector3(groundHalf + 1, 0, 0), Vector3(groundHalf + 50, 0, 0), 500, 0),
        isTrue); // ground laid further on
  });
}
