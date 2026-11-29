import 'dart:typed_data';

import 'package:latlong2/latlong.dart';
import 'package:vector_math/vector_math.dart';

import 'land_cover.dart';
import 'world_build.dart';
import 'world_path.dart';

/// Metres the rider goes from the middle of the ground before it is rebuilt.
const regroundAfter = 300.0;

/// What [planGround] takes.
typedef GroundArgs = ({
  WorldPath path,
  double cx,
  double cz,
  HeightGrid? terrain,
  LandCover? cover,
});

/// Keeps a ground square under the rider: centres it, fetches its real
/// heights and land cover, plans it, and hands each plan to [onGround].
/// Work overtaken by a newer square (or a new course, or [stop]) is dropped.
///
/// The first ground of a course goes down as soon as its heights are in;
/// scenery that has to be fetched follows, the old ground staying meanwhile.
/// Where there are no real heights (no [heights] source, offline, or ground
/// that is not this road's, like a Compete course out at sea) it is
/// made-up country; where land cover cannot be had, generic country.
class GroundStream {
  GroundStream({
    required this.heights,
    required this.cover,
    required this.plan,
    required this.onGround,
    required this.onScenery,
  });

  /// Real heights at points; null where there are none (web).
  final Future<List<double>> Function(List<LatLng>)? heights;

  /// Land cover in the box south, west, north, east; null where none (web).
  final Future<LandCover> Function(double s, double w, double n, double e)?
      cover;

  /// Works out a ground square; off the UI thread in the app.
  final Future<GroundPlan> Function(GroundArgs) plan;

  /// A new ground square centred on ([cx], [cz]) is ready to swap in.
  final void Function(GroundPlan plan, double cx, double cz) onGround;

  /// Scenery for the square is being fetched (true), or no longer (false).
  final void Function(bool loading) onScenery;

  WorldPath? _path;
  Vector2? _centre;
  bool _hasGround = false;
  int _gen = 0;

  /// Starts afresh on [path] around [at], dropping any ground in progress.
  void start(WorldPath path, Vector3 at) {
    _path = path;
    _hasGround = false;
    _reground(at);
  }

  /// The rider is at [at]: past [regroundAfter] from the middle of the
  /// ground, a new square is built around them.
  void follow(Vector3 at) {
    final c = _centre;
    if (c != null && (Vector2(at.x, at.z) - c).length > regroundAfter) {
      _reground(at);
    }
  }

  /// Drops any ground in progress; nothing more is handed over until [start].
  void stop() {
    _gen++;
    _path = null;
    _centre = null;
  }

  /// To the nearest 100 m, so riding back and forth does not rebuild the
  /// ground every frame.
  static double _snap(double v) => (v / 100).round() * 100.0;

  Future<void> _reground(Vector3 at) async {
    final path = _path!;
    final cx = _snap(at.x), cz = _snap(at.z);
    _centre = Vector2(cx, cz);
    final gen = ++_gen;
    bool stale() => gen != _gen;
    final terrain = await _terrainAround(path, cx, cz);
    if (stale()) return; // moved on meanwhile
    final first = !_hasGround;
    if (first || terrain == null) {
      await _build(gen, path, cx, cz, terrain, null);
    }
    // Only a real place has land cover.
    if (terrain == null || stale()) return;
    onScenery(true);
    final cover = await _coverAround(path, cx, cz);
    if (stale()) return;
    onScenery(false);
    if (cover != null || !first) {
      await _build(gen, path, cx, cz, terrain, cover);
    }
  }

  Future<HeightGrid?> _terrainAround(WorldPath path, double cx, double cz) async {
    final source = heights;
    if (source == null) return null;
    final x0 = cx - groundHalf, z0 = cz - groundHalf;
    try {
      final h = await source([
        for (var r = 0; r < groundPosts; r++)
          for (var c = 0; c < groundPosts; c++)
            path.latLngOf(x0 + c * groundCell, z0 + r * groundCell),
      ]);
      final grid = HeightGrid(x0, z0, groundCell, groundPosts,
          Float64List.fromList([for (final y in h) y - path.baseHeight]));
      return grid.fits(path.near(cx, cz, groundHalf)) ? grid : null;
    } catch (_) {
      return null; // offline or a bad tile: keep the made-up hills
    }
  }

  Future<LandCover?> _coverAround(WorldPath path, double cx, double cz) async {
    final source = cover;
    if (source == null) return null;
    final sw = path.latLngOf(cx - groundHalf, cz - groundHalf);
    final ne = path.latLngOf(cx + groundHalf, cz + groundHalf);
    try {
      return await source(sw.latitude, sw.longitude, ne.latitude, ne.longitude);
    } catch (_) {
      return null; // offline or the service busy
    }
  }

  Future<void> _build(int gen, WorldPath path, double cx, double cz,
      HeightGrid? terrain, LandCover? cover) async {
    final p = await plan(
        (path: path, cx: cx, cz: cz, terrain: terrain, cover: cover));
    if (gen != _gen) return;
    _hasGround = true;
    onGround(p, cx, cz);
  }
}
