import 'package:vector_math/vector_math.dart';

import 'route.dart';
import 'world_build.dart';

/// When the World view lays its road and ground afresh, and which of its
/// builds is still wanted. A build runs off the UI thread; one that finishes
/// after the course changed (or got its heights) is for a world no longer
/// shown, and is dropped.
class SceneBuilds {
  (RideCourse, bool)? _for;
  int _gen = 0;

  /// A new build's number when [course], now with or without [heights], is
  /// not what was last built for; null while the current build still fits.
  int? next(RideCourse course, {required bool heights}) {
    final key = (course, heights);
    if (key == _for) return null;
    _for = key;
    return ++_gen;
  }

  /// Whether build [gen] is the one wanted: any later [next] drops it.
  bool current(int gen) => gen == _gen;
}

/// Whether a road piece from [a] to [b] has ground under it, on the square
/// laid around ([cx], [cz]). Beyond it the road would hang in the sky.
bool onGround(Vector3 a, Vector3 b, double cx, double cz) {
  bool on(Vector3 p) =>
      (p.x - cx).abs() < groundHalf && (p.z - cz).abs() < groundHalf;
  return on(a) || on(b);
}
