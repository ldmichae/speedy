import 'package:latlong2/latlong.dart';

import 'elevation.dart';
import 'route.dart';
import 'route_service.dart';

/// One stretch between two waypoints. [path] is null while it snaps.
class _Leg {
  _Leg(this.from, this.to, [this.path]);
  final LatLng from, to;
  List<LatLng>? path;
  bool snapped = true;
}

/// A route being drawn or edited: its waypoints and the road between each
/// pair. New stretches snap to roads; an edited route's saved stretches
/// stay exactly as they were (an imported track is not re-routed, and the
/// road profile applies only to points added now). Elevation stands until
/// the route changes.
class RouteDraft {
  RouteDraft(this._snapper, {SavedRoute? initial, LatLng? startAt})
      : _initial = initial,
        elevation = initial?.elevation {
    if (initial != null) {
      _points.addAll(initial.waypoints);
      _legs.addAll(_split(initial));
    } else if (startAt != null) {
      _points.add(startAt);
    }
  }

  final RouteSnapper _snapper;
  final SavedRoute? _initial;
  final _points = <LatLng>[];
  final _legs = <_Leg>[];
  bool _changed = false;

  /// The route's heights: the saved ones until it changes, or ones looked
  /// up for it since.
  ElevationProfile? elevation;

  List<LatLng> get points => List.unmodifiable(_points);

  /// Whether a route can be made: two points, every stretch in.
  bool get complete => _points.length >= 2 && !loading;

  /// A stretch is still snapping.
  bool get loading => _legs.any((l) => l.path == null);

  /// A stretch could not snap and is drawn straight.
  bool get anyStraight => _legs.any((l) => !l.snapped);

  /// The road through every point, straight where a stretch is loading.
  List<LatLng> get path => [
        for (final (i, l) in _legs.indexed)
          ...(l.path ?? [l.from, l.to]).skip(i == 0 ? 0 : 1),
      ];

  /// Adds [p] and snaps the stretch to it with [profile]. The point is in
  /// at once; the future completes when its road has loaded.
  Future<void> add(LatLng p, {RoadProfile profile = RoadProfile.car}) async {
    _change();
    _points.add(p);
    if (_points.length < 2) return;
    final leg = _Leg(_points[_points.length - 2], p);
    _legs.add(leg);
    final (path, ok) =
        await snapOrStraight(_snapper, leg.from, leg.to, profile: profile);
    if (!_legs.contains(leg)) return; // undone meanwhile
    leg
      ..path = path
      ..snapped = ok;
  }

  void undo() {
    if (_points.isEmpty) return;
    _change();
    _points.removeLast();
    if (_legs.isNotEmpty) _legs.removeLast();
  }

  void clear() {
    _change();
    _points.clear();
    _legs.clear();
  }

  /// The finished route, named [name]. An unchanged route comes back with
  /// its saved path as it was.
  SavedRoute toRoute(String name) {
    final saved = _initial;
    final path = !_changed && saved != null
        ? saved.path
        // About 5 m of detail is plenty and keeps long routes small to store.
        : simplifyPath(this.path);
    return SavedRoute(name, List.of(_points), path, elevation: elevation);
  }

  void _change() {
    _changed = true;
    elevation = null;
  }

  /// The saved path cut at each waypoint into fixed stretches: at the path
  /// point nearest each waypoint, in order, leaving room for the rest.
  static List<_Leg> _split(SavedRoute r) {
    final w = r.waypoints, p = r.path;
    if (w.length < 2) return [];
    final cuts = <int>[0];
    for (var k = 1; k < w.length - 1; k++) {
      // shortcut: nearest point ahead, so a route that passes a waypoint
      // twice may cut at the wrong pass; upgrade to a match along the
      // cumulative distance if out-and-back edits go wrong.
      var best = cuts.last;
      var bestD = double.infinity;
      for (var i = cuts.last; i <= p.length - 1 - (w.length - 1 - k); i++) {
        final d = pathLength([w[k], p[i]]);
        if (d < bestD) {
          bestD = d;
          best = i;
        }
      }
      cuts.add(best);
    }
    cuts.add(p.length - 1);
    return [
      for (var k = 0; k < w.length - 1; k++)
        _Leg(w[k], w[k + 1], [
          ...p.sublist(cuts[k], cuts[k + 1] + 1),
          if (cuts[k] == cuts[k + 1]) p[cuts[k]], // a leg needs two points
        ]),
    ];
  }
}
