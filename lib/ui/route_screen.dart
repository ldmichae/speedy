import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../core/elevation.dart';
import '../core/route.dart';
import '../core/route_draft.dart';
import '../core/units.dart';
import '../core/route_service.dart';
import '../devices/trainer.dart';
import 'elevation_chart.dart';
import 'elevation_service.dart';
import 'gpx_import.dart';
import 'route_controller.dart';
import 'route_map.dart';
import 'navigation.dart';
import 'strava_controller.dart';
import 'strava_ui.dart';
import 'trainer_controller.dart';
import 'units_controller.dart';
import 'ride_session.dart';

class RoutesScreen extends ConsumerWidget {
  const RoutesScreen({super.key});

  Future<void> _edit(BuildContext context, WidgetRef ref, SavedRoute r) async {
    final edited = await Navigator.of(context).push<SavedRoute>(
      MaterialPageRoute(
          builder: (_) => RouteEditor(
              title: 'Edit route', initialName: r.name, initial: r)),
    );
    if (edited != null) ref.read(routesProvider.notifier).replace(r, edited);
  }

  Future<void> _draw(BuildContext context, WidgetRef ref) async {
    final route = await Navigator.of(context).push<SavedRoute>(
      MaterialPageRoute(builder: (_) => const RouteEditor()),
    );
    if (route != null) ref.read(routesProvider.notifier).add(route);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final routes = ref.watch(routesProvider);
    final connected = ref.watch(trainerControllerProvider
        .select((s) => s.status == TrainerStatus.connected));
    return Scaffold(
      floatingActionButton: Column(mainAxisSize: MainAxisSize.min, children: [
        FloatingActionButton.small(
          heroTag: 'import-gpx',
          tooltip: 'Import GPX',
          onPressed: () async {
            final r = await pickGpxRoute(context);
            if (r != null) ref.read(routesProvider.notifier).add(r);
          },
          child: const Icon(Icons.upload_file),
        ),
        if (!kIsWeb && ref.watch(stravaProvider) != null) ...[
          const SizedBox(height: 12),
          FloatingActionButton.small(
            heroTag: 'import-strava',
            tooltip: 'Import from Strava',
            onPressed: () async {
              final r = await pickStravaRoute(context, ref);
              if (r != null) ref.read(routesProvider.notifier).add(r);
            },
            child: const Icon(Icons.cloud_download_outlined),
          ),
        ],
        const SizedBox(height: 12),
        FloatingActionButton.extended(
          heroTag: 'draw-route',
          onPressed: () => _draw(context, ref),
          icon: const Icon(Icons.add),
          label: const Text('Draw a route'),
        ),
      ]),
      body: routes.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('No routes yet. Draw one on the map, then ride it '
                    'and watch the dot move.'),
              ),
            )
          : ListView(
              padding: const EdgeInsets.only(top: 8, bottom: 88),
              children: [
                  for (final r in routes)
                    ListTile(
                      leading: r.elevation == null
                          ? const Icon(Icons.route)
                          : SizedBox(
                              width: 96,
                              child: ElevationChart(
                                  profile: r.elevation!, height: 48)),
                      title: Text(r.name),
                      subtitle: Text(routeDistanceText(
                              r.lengthMeters, ref.watch(rideUnitsProvider)) +
                          (r.elevation == null
                              ? ''
                              : ' · ↑ ${elevationText(r.elevation!.climb, ref.watch(rideUnitsProvider))}')),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        IconButton(
                          tooltip: 'Edit',
                          icon: const Icon(Icons.edit_outlined),
                          onPressed: () => _edit(context, ref, r),
                        ),
                        IconButton(
                          tooltip: 'Delete',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () =>
                              ref.read(routesProvider.notifier).delete(r),
                        ),
                        IconButton.filled(
                          tooltip: !connected
                              ? 'Connect a trainer to ride'
                              : r.elevation != null
                                  ? 'Ride this route on the road: the trainer '
                                      'follows its climbs (starts recording)'
                                  : 'Ride this route in ERG; it has no '
                                      'elevation for the road (starts '
                                      'recording)',
                          icon: const Icon(Icons.play_arrow),
                          onPressed: connected
                              ? () {
                                  // On the road where it can be; ERG or Road
                                  // can be switched on the ride screen.
                                  ref
                                      .read(rideSessionProvider.notifier)
                                      .startRoute(r, simulate: true);
                                  ref.read(pageProvider.notifier).state =
                                      AppPage.ride;
                                }
                              : null,
                        ),
                      ]),
                    ),
                ]),
    );
  }
}

/// Click the map to add waypoints; each stretch snaps to roads. Pops the
/// finished [SavedRoute].
class RouteEditor extends ConsumerStatefulWidget {
  const RouteEditor({
    super.key,
    this.title = 'Draw a route',
    this.initialName = '',
    this.startAt,
    this.fetchElevationOnSave = true,
    this.initial,
  });

  final String title;
  final String initialName;

  /// Edits this route: see [RouteDraft]. Its saved road between waypoints
  /// stays; elevation stands until a point is added, undone or cleared.
  final SavedRoute? initial;

  /// Pre-places the first point (a tour stage continues where the last ended).
  final LatLng? startAt;

  /// Single routes look up elevation when saved; tour stages leave it until
  /// asked for (or until a ride needs it).
  final bool fetchElevationOnSave;

  @override
  ConsumerState<RouteEditor> createState() => _RouteEditorState();
}

class _RouteEditorState extends ConsumerState<RouteEditor> {
  late final _name = TextEditingController(text: widget.initialName);
  late final _draft = RouteDraft(ref.read(routeSnapperProvider),
      initial: widget.initial, startAt: widget.startAt);

  bool _elevLoading = false;
  String? _elevError;

  Future<void> _add(LatLng p) async {
    final snapped =
        _draft.add(p, profile: ref.read(roadProfileProvider));
    setState(() {});
    await snapped;
    if (mounted) setState(() {});
  }

  void _undo() => setState(_draft.undo);

  void _clear() => setState(_draft.clear);

  SavedRoute _route() {
    final name = _name.text.trim();
    return _draft.toRoute(name.isEmpty ? 'Untitled route' : name);
  }

  /// Looks up heights for the drawn path; a failure is shown, not fatal.
  Future<void> _loadElevation() async {
    setState(() {
      _elevLoading = true;
      _elevError = null;
    });
    try {
      final e = await ref.read(elevationServiceProvider).profile(_route());
      if (mounted) setState(() => _draft.elevation = e);
    } on ElevationRateLimited catch (e) {
      if (mounted) {
        setState(() => _elevError = 'The free elevation service is busy. Try '
            'again in ${(e.retryAfter.inSeconds / 60).ceil()} min, or save '
            'without it.');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _elevError = 'Could not load elevation. The route can '
            'still be saved without it.');
      }
    } finally {
      if (mounted) setState(() => _elevLoading = false);
    }
  }

  Future<void> _save() async {
    if (widget.fetchElevationOnSave &&
        _draft.elevation == null &&
        !_elevLoading) {
      await _loadElevation();
    }
    if (!mounted) return;
    Navigator.of(context).pop(_route());
  }

  @override
  Widget build(BuildContext context) {
    final path = _draft.path;
    final length = path.length < 2 ? 0.0 : pathLength(path);
    final canSave = _draft.complete && !_elevLoading;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          TextButton(
              onPressed: canSave ? _save : null, child: const Text('Save')),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: FlutterMap(
            options: MapOptions(
              initialCenter: widget.initial?.path.first ??
                  widget.startAt ??
                  ref.read(routesProvider).lastOrNull?.path.first ??
                  const LatLng(48, 10),
              initialZoom:
                  widget.initial != null ||
                      widget.startAt != null || ref.read(routesProvider).isNotEmpty
                      ? 13
                      : 4,
              minZoom: minMapZoom,
              maxZoom: maxMapZoom,
              onTap: (_, p) => _add(p),
            ),
            children: [
              ...mapBaseLayers(ref),
              if (path.length >= 2) PolylineLayer(polylines: [routeLine(path)]),
              MarkerLayer(markers: [
                for (final (i, p) in _draft.points.indexed)
                  Marker(
                    point: p,
                    width: 24,
                    height: 24,
                    child: CircleAvatar(
                      backgroundColor: i == 0 ? Colors.green : scheme.primary,
                      child: Text('${i + 1}',
                          style: const TextStyle(
                              fontSize: 11, color: Colors.white)),
                    ),
                  ),
              ]),
              const MapZoomButtons(),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              SegmentedButton<RoadProfile>(
                showSelectedIcon: false,
                segments: [
                  for (final p in RoadProfile.values)
                    ButtonSegment(value: p, label: Text(p.label)),
                ],
                selected: {ref.watch(roadProfileProvider)},
                onSelectionChanged: (s) =>
                    ref.read(roadProfileProvider.notifier).set(s.first),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  ref.watch(roadProfileProvider) == RoadProfile.car
                      ? 'Motorways and tunnels allowed. Cycle paths and '
                          'tracks are not. Applies to points you add next.'
                      : 'Avoids motorways and tunnels, uses cycle paths. '
                          'Applies to points you add next.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _name,
                  decoration: const InputDecoration(labelText: 'Name'),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                  _draft.loading
                      ? 'Snapping…'
                      : routeDistanceText(length, ref.watch(rideUnitsProvider)),
                  style: Theme.of(context).textTheme.titleMedium),
              IconButton(
                tooltip: 'Undo last point',
                icon: const Icon(Icons.undo),
                onPressed: _draft.points.isEmpty ? null : _undo,
              ),
              IconButton(
                tooltip: 'Clear',
                icon: const Icon(Icons.delete_sweep_outlined),
                onPressed: _draft.points.isEmpty ? null : _clear,
              ),
            ]),
            Text(
              _draft.points.isEmpty
                  ? 'Click the map to place the start, then each turn or '
                      'destination. Segments follow roads.'
                  : _draft.anyStraight
                      ? 'Some segments could not snap to roads and are drawn '
                          'straight. Undo and try again, or keep them.'
                      : '${_draft.points.length} points',
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: _draft.anyStraight ? scheme.error : null),
            ),
            if (_draft.elevation != null) ...[
              const SizedBox(height: 8),
              ElevationChart(profile: _draft.elevation!, height: 90),
              Text(elevationSummary(_draft.elevation!, ref.watch(rideUnitsProvider)),
                  style: Theme.of(context).textTheme.bodySmall),
            ] else if (_draft.points.length >= 2 && !_draft.loading)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _elevLoading ? null : _loadElevation,
                  icon: const Icon(Icons.terrain),
                  label: Text(
                      _elevLoading ? 'Loading elevation…' : 'Show elevation'),
                ),
              ),
            if (_elevError != null)
              Text(_elevError!, style: TextStyle(color: scheme.error)),
          ]),
        ),
      ]),
    );
  }
}
