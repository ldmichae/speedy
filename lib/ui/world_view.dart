import 'dart:math' as math;

import 'package:flutter/foundation.dart' show compute, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_scene/scene.dart' hide Material;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../core/ground_stream.dart';
import '../core/land_cover.dart';
import '../core/prefs.dart';
import '../core/region_style.dart';
import '../core/terrain_cache.dart';
import '../core/world_build.dart';
import '../core/world_path.dart';
import '../core/dashboard_layout.dart';
import '../core/course_scene.dart';
import '../core/daylight.dart';
import 'course_riders.dart';
import 'dashboard_tiles.dart';
import 'elevation_chart.dart';
import 'elevation_service.dart';
import 'group_ride_screen.dart';
import 'headlight_controller.dart';
import 'ride_session.dart';
import 'route_tile.dart';
import 'trainer_controller.dart';
import 'units_controller.dart';

/// The course as a 3D road, with you and your Compete rivals riding it, under
/// a HUD: your numbers top left, the map top right, the climb along the
/// bottom.
/// Fills the space it is given. With no course it shows the route tile's
/// "Choose a route" card.
class WorldFocus extends ConsumerStatefulWidget {
  const WorldFocus({super.key});

  @override
  ConsumerState<WorldFocus> createState() => _WorldFocusState();
}


/// A Flutter colour as the engine's linear RGBA.
vm.Vector4 _linear(Color c) => vm.Vector4(math.pow(c.r, 2.2).toDouble(),
    math.pow(c.g, 2.2).toDouble(), math.pow(c.b, 2.2).toDouble(), 1);

/// A node holding [children] (and [mesh], if given).
Node _group(List<Node> children, {Mesh? mesh}) {
  final node = Node(mesh: mesh);
  children.forEach(node.add);
  return node;
}

PhysicallyBasedMaterial _matte([vm.Vector4? color]) => PhysicallyBasedMaterial()
  ..baseColorFactor = color ?? vm.Vector4(1, 1, 1, 1)
  ..metallicFactor = 0
  ..roughnessFactor = 0.9;

/// The rider's cadence (rpm) that their legs turn at; null with no reading.
/// Overridable so the preview can pedal without a trainer.
final riderCadenceProvider = Provider<double?>((ref) =>
    ref.watch(trainerControllerProvider.select((s) => s.latest?.cadenceRpm)));

/// OpenStreetMap land cover for the World view's scenery, each ~2 km cell
/// fetched once and kept on disk. Null on web, which has no real terrain
/// to put it on.
final landCoverProvider = Provider<LandCoverSource?>((ref) {
  if (kIsWeb) return null;
  final client = http.Client();
  ref.onDispose(client.close);
  return LandCoverSource(
      fetch: httpOverpassFetcher(client),
      cache: createTerrainCache(folder: 'landcover', extension: 'json'));
});

/// The trees of one ground square: one instanced mesh per part, so a
/// forest is a handful of draw calls.
class _Trees {
  final _bark = _matte(vm.Vector4(0.12, 0.07, 0.03, 1));
  final _leaf = _matte(); // tinted per tree
  late final trunks = InstancedMesh(
      geometry: CylinderGeometry(bottomRadius: 0.25, topRadius: 0.2, height: 2),
      material: _bark);
  late final palmTrunks = InstancedMesh(
      geometry:
          CylinderGeometry(bottomRadius: 0.16, topRadius: 0.12, height: 7),
      material: _bark);
  late final cones = InstancedMesh(
      geometry: CylinderGeometry(bottomRadius: 2.2, topRadius: 0, height: 6),
      material: _leaf);
  late final balls = InstancedMesh(
      geometry: SphereGeometry(radius: 1, segments: 12, rings: 8),
      material: _leaf);

  /// A [kind] of tree on the ground at ([x], [y], [z]), [size] times the
  /// usual, its green varied by [r] (0..1).
  void add(TreeKind kind, double x, double y, double z, double size, double r) {
    vm.Matrix4 at(double up, vm.Vector3 scale) =>
        vm.Matrix4.translation(vm.Vector3(x, y + up * size, z))
          ..scaleByVector3(scale * size);
    final one = vm.Vector3.all(1);
    switch (kind) {
      case TreeKind.conifer:
        trunks.addInstance(at(1, one));
        cones.addInstance(at(4.5, one),
            color: vm.Vector4(0.03, 0.10 + 0.04 * r, 0.03, 1));
      case TreeKind.broadleaf:
        trunks.addInstance(at(1.2, vm.Vector3(1, 1.2, 1)));
        balls.addInstance(at(4.2, vm.Vector3(2.4, 2.1, 2.4)),
            color: vm.Vector4(0.05 + 0.05 * r, 0.15 + 0.03 * r, 0.03, 1));
      case TreeKind.palm:
        palmTrunks.addInstance(at(3.5, one));
        balls.addInstance(at(7, vm.Vector3(2.6, 0.6, 2.6)),
            color: vm.Vector4(0.09, 0.20, 0.04, 1));
      case TreeKind.bush:
        balls.addInstance(at(0.6, vm.Vector3(1.3, 0.9, 1.3)),
            color: vm.Vector4(0.07 + 0.03 * r, 0.13, 0.04, 1));
    }
  }

  List<Node> nodes() => [
        for (final m in [trunks, palmTrunks, cones, balls])
          if (m.instanceCount > 0)
            Node()..addComponent(InstancedMeshComponent(m)),
      ];
}

/// The sky with a spinner and what the world is busy with, while it is
/// built.
class _WorldLoading extends StatelessWidget {
  const _WorldLoading(this.status);
  final String status;

  @override
  Widget build(BuildContext context) {
    final sky = Daylight.at(DateTime.now()).horizon;
    return ColoredBox(
      // The sky's horizon, so the reveal does not flash.
      color: Color.fromARGB(
          255,
          (math.pow(sky.r, 1 / 2.2) * 255).round(),
          (math.pow(sky.g, 1 / 2.2) * 255).round(),
          (math.pow(sky.b, 1 / 2.2) * 255).round()),
      child: Center(
        child: Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text(status,
                  key: const Key('worldLoading'),
                  style: Theme.of(context).textTheme.titleMedium),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Whether the World view's gear readout is full size (number and bar) or
/// minimised to a small chip. Remembered between rides.
final worldGearExpandedProvider =
    NotifierProvider<WorldGearExpanded, bool>(WorldGearExpanded.new);

class WorldGearExpanded extends PersistedNotifier<bool> {
  static const _key = 'worldGearExpanded';

  @override
  bool get defaults => true;

  @override
  bool? read(SharedPreferences p) => p.getBool(_key);

  @override
  Future<void> write(SharedPreferences p, bool v) => p.setBool(_key, v);

  void toggle() => put(!state);
}

/// Just ride: the World view hides its numbers, map and climb, leaving only
/// the road and your gear. Remembered between rides.
final worldJustRideProvider =
    NotifierProvider<WorldJustRide, bool>(WorldJustRide.new);

class WorldJustRide extends PersistedNotifier<bool> {
  static const _key = 'worldJustRide';

  @override
  bool get defaults => false;

  @override
  bool? read(SharedPreferences p) => p.getBool(_key);

  @override
  Future<void> write(SharedPreferences p, bool v) => p.setBool(_key, v);

  void toggle() => put(!state);
}

/// Switches Just ride on and off.
class _JustRideButton extends ConsumerWidget {
  const _JustRideButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(worldJustRideProvider);
    return IconButton(
      key: const Key('justRide'),
      tooltip: on ? 'Show numbers' : 'Just ride',
      isSelected: on,
      onPressed: ref.read(worldJustRideProvider.notifier).toggle,
      style: IconButton.styleFrom(
        backgroundColor:
            Theme.of(context).colorScheme.surface.withValues(alpha: 0.9),
      ),
      icon: const Icon(Icons.fullscreen),
      selectedIcon: const Icon(Icons.fullscreen_exit),
    );
  }
}

/// Switches your bike's headlight; a Zwift Ride or Click v2 can too.
class _HeadlightButton extends ConsumerWidget {
  const _HeadlightButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(headlightProvider);
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      key: const Key('headlight'),
      tooltip: on ? 'Headlight off' : 'Headlight on',
      isSelected: on,
      onPressed: ref.read(headlightProvider.notifier).toggle,
      style: IconButton.styleFrom(
        backgroundColor: on
            ? scheme.primaryContainer
            : scheme.surface.withValues(alpha: 0.9),
      ),
      icon: const Icon(Icons.flashlight_off_outlined),
      selectedIcon: const Icon(Icons.flashlight_on),
    );
  }
}

/// Your virtual gear in the bottom-right corner, big enough to read
/// mid-effort, popping each time you shift so the shift is felt on screen
/// too. Tap it to minimise it to a chip, or to bring it back. Only while
/// the trainer simulates a road: gears do nothing in ERG.
class _GearReadout extends ConsumerWidget {
  const _GearReadout();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final simulating = ref.watch(rideSessionProvider.select((s) => s.road));
    final gear = ref.watch(trainerControllerProvider.select((s) => s.gear));
    final expanded = ref.watch(worldGearExpandedProvider);
    if (!simulating) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final number = Text('$gear',
        key: const Key('worldGear'),
        style: TextStyle(
            fontSize: expanded ? 34 : 22,
            fontWeight: FontWeight.w700,
            height: 1,
            fontFeatures: const [FontFeature.tabularFigures()]));
    final chevron = Icon(expanded ? Icons.expand_more : Icons.expand_less,
        size: 18, color: scheme.onSurfaceVariant);
    final body = expanded
        ? SizedBox(
            width: 132,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                Text('Gear', style: theme.textTheme.labelLarge),
                const SizedBox(width: 2),
                chevron,
                const Spacer(),
                number,
              ]),
              const SizedBox(height: 6),
              GearBar(gear: gear, height: 14),
            ]),
          )
        : Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.settings_outlined,
                size: 16, color: scheme.onSurfaceVariant),
            const SizedBox(width: 6),
            number,
            const SizedBox(width: 2),
            chevron,
          ]);
    // Keyed by gear: every shift starts the pop again.
    return TweenAnimationBuilder<double>(
      key: ValueKey(gear),
      tween: Tween(begin: 1, end: 0),
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOutCubic,
      builder: (context, pop, child) => Transform.scale(
        // Grows from its corner, into the scene rather than off the edge.
        alignment: Alignment.bottomRight,
        scale: 1 + (expanded ? 0.3 : 0.2) * pop,
        child: Material(
          color: Color.lerp(scheme.surface.withValues(alpha: 0.9),
              scheme.primaryContainer, pop),
          borderRadius: BorderRadius.circular(expanded ? 16 : 999),
          clipBehavior: Clip.antiAlias,
          child: child,
        ),
      ),
      child: Tooltip(
        message: expanded ? 'Minimise the gear' : 'Show the gear bar',
        child: InkWell(
          key: const Key('worldGearToggle'),
          onTap: ref.read(worldGearExpandedProvider.notifier).toggle,
          child: Padding(
            padding: expanded
                ? const EdgeInsets.fromLTRB(14, 8, 14, 10)
                : const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: body,
          ),
        ),
      ),
    );
  }
}

/// Says scenery is still on its way while the world is already ridable.
class _SceneryChip extends StatelessWidget {
  const _SceneryChip();

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(999),
        ),
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 2)),
            SizedBox(width: 8),
            Text('Loading scenery…'),
          ]),
        ),
      );
}

/// Ghosts record no cadence: they pedal at this while they are moving.
const _ghostRpm = 85.0;

/// A rider on a bike, facing +z, wheels on y = 0, whose legs turn the
/// cranks at the cadence given to [pedal].
/// Another rider's bike, the follower easing it between readings, the
/// last reading it followed, and its lane slot.
class _Other {
  _Other(this.bike, this.slot);
  final _Bike bike;
  final int slot;
  final follower = MeterFollower();
  int? reading;
}

class _Bike {
  _Bike(Color color) {
    final paint = _matte(_linear(color));
    final dark = _matte(vm.Vector4(0.02, 0.02, 0.02, 1));
    final wheel = TorusGeometry(radius: 0.34, tubeRadius: 0.035);
    final upright = vm.Quaternion.axisAngle(vm.Vector3(0, 0, 1), math.pi / 2);
    final arm = CuboidGeometry(vm.Vector3(0.03, _crank, 0.03));
    _cranks = _group([
      // One arm up on the left, one down on the right, as on a real bike.
      Node(mesh: Mesh(arm, dark))..position = vm.Vector3(-0.1, _crank / 2, 0),
      Node(mesh: Mesh(arm, dark))..position = vm.Vector3(0.1, -_crank / 2, 0),
    ])
      ..position = _bracket;
    final segment = CapsuleGeometry(radius: 0.065, height: _limb - 0.13);
    for (final _ in const [0, 1]) {
      _legs.add(
          (Node(mesh: Mesh(segment, dark)), Node(mesh: Mesh(segment, dark))));
    }
    root = _group([
      for (final z in const [-0.5, 0.5])
        Node(mesh: Mesh(wheel, dark))
          ..position = vm.Vector3(0, 0.34, z)
          ..rotation = upright,
      Node(mesh: Mesh(CuboidGeometry(vm.Vector3(0.06, 0.06, 1.0)), paint))
        ..position = vm.Vector3(0, 0.6, 0),
      // Torso leaning over the bars.
      Node(mesh: Mesh(CapsuleGeometry(radius: 0.17, height: 0.45), paint))
        ..position = vm.Vector3(0, 1.05, 0.05)
        ..rotation = vm.Quaternion.axisAngle(vm.Vector3(1, 0, 0), 1.0),
      Node(mesh: Mesh(SphereGeometry(radius: 0.13), paint))
        ..position = vm.Vector3(0, 1.32, 0.42),
      _cranks,
      // Contact shadow: a dark patch on the road under the bike, in place of
      // cast shadows (whose shaders froze the app while they compiled).
      Node(
          mesh: Mesh(
              CylinderGeometry(bottomRadius: 1, topRadius: 1, height: 0.01),
              // Unlit: a lit one catches the sky's sheen and reads grey.
              UnlitMaterial()
                ..baseColorFactor = vm.Vector4(0.02, 0.02, 0.025, 1)))
        ..position = vm.Vector3(0, 0.015, 0.05)
        ..scale = vm.Vector3(0.22, 1, 0.7),
      for (final (thigh, shin) in _legs) ...[thigh, shin],
    ]);
    pedal(0, 0);
  }

  late final Node root;
  late final Node _cranks;
  final _legs = <(Node, Node)>[];
  double _angle = 0; // left crank, radians from the top, forwards

  static const _crank = 0.17, _limb = 0.43; // metres
  static final _bracket = vm.Vector3(0, 0.30, 0);

  /// Turns the cranks [dt] seconds' worth at [rpm], legs following.
  void pedal(double rpm, double dt) {
    _angle = (_angle + rpm / 60 * 2 * math.pi * dt) % (2 * math.pi);
    _cranks.rotation = vm.Quaternion.axisAngle(vm.Vector3(1, 0, 0), _angle);
    for (final (i, (thigh, shin)) in _legs.indexed) {
      final hip = vm.Vector3(i == 0 ? -0.12 : 0.12, 0.92, -0.18);
      final leg = legPose(hip, _bracket, _crank, _angle + i * math.pi,
          thigh: _limb, shin: _limb);
      _between(thigh, hip, leg.knee);
      _between(shin, leg.knee, leg.foot);
    }
  }

  /// Lays a Y-aligned capsule [node] from [a] to [b] (both at the same x).
  static void _between(Node node, vm.Vector3 a, vm.Vector3 b) {
    final d = b - a;
    node
      ..position = (a + b) * 0.5
      ..rotation =
          vm.Quaternion.axisAngle(vm.Vector3(1, 0, 0), math.atan2(d.z, d.y));
  }
}

class _WorldFocusState extends ConsumerState<WorldFocus> {
  final _scene = Scene();
  final _clock = Stopwatch()..start();
  final _me = MeterFollower();
  final _others = <String, _Other>{}; // by [CourseRider.id]
  double _cadence = 0;
  bool _ready = false; // the engine's own resources are loaded

  /// What the world is busy with before it can be shown.
  String _status = 'Starting the 3D engine…';

  /// OpenStreetMap scenery is on its way for the ground around the rider.
  bool _sceneryLoading = false;

  WorldPath? _path;
  final _builds = SceneBuilds();
  Node? _road, _ground;

  late final GroundStream _groundStream;
  late final _rider = _Bike(const Color(0xFF2563EB));
  double _m = 0;

  double get _now => _clock.elapsedMicroseconds / 1e6;

  /// The road and some ground are in: the world can be shown.
  bool get _built => _road != null && _ground != null;

  @override
  void initState() {
    super.initState();
    _groundStream = GroundStream(
      heights: ref.read(terrainTilesProvider)?.elevations,
      cover: ref.read(landCoverProvider)?.around,
      plan: (a) => compute(planGround, a),
      onGround: _swapGround,
      onScenery: (loading) => setState(() => _sceneryLoading = loading),
    );
    // Read every frame, so kept here rather than rebuilding the widget.
    ref.listenManual(riderCadenceProvider, (_, rpm) => _cadence = rpm ?? 0,
        fireImmediately: true);
    // Added only while on, so a rider who never uses it never compiles the
    // spot-light shader (shader compiles have frozen Windows before).
    ref.listenManual(headlightProvider, (_, on) {
      final lit = _rider.root.children.contains(_headlight);
      if (on && !lit) _rider.root.add(_headlight);
      if (!on && lit) _rider.root.remove(_headlight);
    }, fireImmediately: true);
    Scene.initializeStaticResources().then((_) {
      if (!mounted) return;
      _scene
        ..skybox = Skybox(_skySource = GradientSkySource())
        // No cast shadows or ambient occlusion: their shaders took ~10 s to
        // compile on Windows (OpenGL), every launch, freezing the app. The
        // riders get contact shadows instead (see _Bike).
        ..directionalLight = DirectionalLight()
        ..environmentSettings = EnvironmentSettings(
          toneMapping: ToneMappingMode.aces,
          // Hides the edge of the ground built around the rider.
          fogEnabled: true,
          fogMode: FogMode.linear,
          fogStart: 150,
          fogEnd: groundHalf - regroundAfter - 50,
        )
        ..add(_rider.root);
      _applyDaylight();
      setState(() => _ready = true);
    });
  }

  /// A warm beam from your handlebars down the road; bright enough to matter
  /// only at dusk and night.
  late final _headlight = Node()
    ..position = vm.Vector3(0, 1.0, 0.6)
    ..addComponent(SpotLightComponent(SpotLight(
      color: vm.Vector3(1, 0.93, 0.8),
      intensity: 150,
      range: 45,
      direction: vm.Vector3(0, -0.12, 1),
      innerConeAngle: 0.22,
      outerConeAngle: 0.45,
    )));

  late GradientSkySource _skySource;
  int? _daylightMinute;

  /// Sets the sky, sun and fog for the time on the device clock, once a
  /// minute.
  void _applyDaylight() {
    final now = DateTime.now();
    if (now.minute == _daylightMinute) return;
    _daylightMinute = now.minute;
    final d = Daylight.at(now);
    _skySource
      ..horizonColor = d.horizon
      ..zenithColor = d.zenith
      ..groundColor = d.horizon * 0.3
      ..sunDirection = d.toSun
      // No sun disc below the horizon.
      ..sunColor = vm.Vector3(3, 2.7, 2.2) * (d.sunHeight > 0 ? 1.0 : 0.0);
    _scene.directionalLight!
      ..direction = d.lightDirection
      ..color = d.lightColor
      ..intensity = d.lightIntensity;
    _scene.environmentIntensity = d.ambient;
    _scene.fog.color.setFrom(d.horizon);
  }

  @override
  void dispose() {
    _groundStream.stop();
    _scene.dispose();
    super.dispose();
  }

  /// Puts [node] at [m] metres, [lane] metres right of the centre line.
  void _place(Node node, double m, double lane) {
    final path = _path!;
    final h = path.heading(m);
    final p = path.at(m) + WorldPath.rightOf(h) * lane;
    node.lookAtFrom(p, p + h);
  }

  late final _asphalt = _matte(vm.Vector4(0.06, 0.06, 0.065, 1))
    ..doubleSided = true;
  late final _paint = _matte(vm.Vector4(0.9, 0.9, 0.85, 1))
    ..doubleSided = true
    ..depthLayer = 1; // lies on the asphalt
  late final _grass = _matte(); // coloured per vertex
  late final _walls = _matte()..doubleSided = true; // coloured per vertex

  /// Uploads arrays worked out off the UI thread.
  static MeshGeometry _mesh(MeshArrays a) => MeshGeometry.fromArrays(
      positions: a.positions,
      normals: a.normals,
      colors: a.colors,
      indices: a.indices,
      retainCpuData: false);

  /// Each road piece and its ends, so pieces off the ground can be hidden.
  var _pieces = <(Node, vm.Vector3, vm.Vector3)>[];

  /// Shows only the road on the ground square around ([cx], [cz]): beyond
  /// it the road would hang in the sky over nothing.
  void _showRoadNear(double cx, double cz) {
    for (final (node, a, b) in _pieces) {
      node.visible = onGround(a, b, cx, cz);
    }
  }

  /// Starts building the world afresh when the course changes (or gets its
  /// heights): the road off the UI thread, then the ground around the
  /// rider. The loading card shows until both are in.
  void _syncCourse(RouteProgress p) {
    final gen = _builds.next(p.course,
        heights: p.course.elevationAt(p.meters) != null);
    if (gen == null) return;
    _groundStream.stop(); // ground still loading for the old course is dropped
    for (final old in [_road, _ground]) {
      if (old != null) _scene.remove(old);
    }
    _road = _ground = null;
    _sceneryLoading = false;
    _status = 'Laying the road…';
    final path = _path = WorldPath.of(p.course);
    final start = path.at(p.meters);
    () async {
      final pieces = await compute(planRoad, path);
      if (!mounted || !_builds.current(gen)) return;
      _pieces = [
        for (final piece in pieces)
          (
            _group([
              Node(mesh: Mesh(_mesh(piece.asphalt), _asphalt)),
              if (piece.paint case final paint?)
                Node(mesh: Mesh(_mesh(paint), _paint)),
            ]),
            piece.from,
            piece.to,
          ),
      ];
      _scene.add(_road = _group([for (final (node, _, _) in _pieces) node]));
      setState(() => _status = 'Shaping the land…');
      _groundStream.start(path, start);
    }();
  }

  /// Swaps a ground square centred on ([cx], [cz]) in for the last one.
  void _swapGround(GroundPlan plan, double cx, double cz) {
    final trees = _Trees();
    for (final t in plan.trees) {
      trees.add(t.kind, t.x, t.y, t.z, t.size, t.r);
    }
    final ground = _group([
      for (final tile in plan.tiles) Node(mesh: Mesh(_mesh(tile), _grass)),
      ...trees.nodes(),
      for (final b in plan.buildings) Node(mesh: Mesh(_mesh(b), _walls)),
    ]);
    final shown = _built;
    if (_ground case final old?) _scene.remove(old);
    _scene.add(_ground = ground);
    _showRoadNear(cx, cz);
    if (!shown && _built) setState(() {}); // the world can be shown now
  }

  /// A bike for each of [riders], kept by who they are; each follows only
  /// new readings, so one heard once a second keeps riding in between.
  void _syncOthers(List<CourseRider> riders) {
    final ids = {for (final r in riders) r.id};
    for (final id in [..._others.keys]) {
      if (!ids.contains(id)) _scene.remove(_others.remove(id)!.bike.root);
    }
    for (final r in riders) {
      final o = _others.putIfAbsent(r.id, () {
        final o = _Other(_Bike(r.color), r.slot);
        _scene.add(o.bike.root);
        return o;
      });
      if (o.reading != r.reading) {
        o.reading = r.reading;
        o.follower.update(r.meters, _now);
      }
    }
  }

  /// Lanes either side of yours: 1.4 m right, 1.4 m left, 2.4 m right...
  static double _lane(int i) => (i.isEven ? 1 : -1) * (i < 2 ? 1.4 : 2.4);

  void _tick(Duration _, double dt) {
    final path = _path;
    if (path == null || !_built) return;
    _applyDaylight();
    final now = _now;
    _m = _me.advance(dt, now);
    _place(_rider.root, _m, 0);
    _rider.pedal(_cadence, dt);
    for (final o in _others.values) {
      _place(o.bike.root, o.follower.advance(dt, now), _lane(o.slot));
      o.bike.pedal(o.follower.speed > 0.5 ? _ghostRpm : 0, dt);
    }
    _groundStream.follow(path.at(_m));
  }

  Camera _camera(Duration _) {
    final path = _path;
    if (path == null) return PerspectiveCamera();
    // Behind you along the road, so the camera follows it round bends.
    final eye = path.at(_m - 7)..y = math.max(path.at(_m - 7).y, path.at(_m).y);
    return PerspectiveCamera(
      fovRadiansY: 55 * vm.degrees2Radians,
      position: eye + vm.Vector3(0, 2.6, 0),
      target: path.at(_m + 12) + vm.Vector3(0, 1.2, 0),
      fovFar: 2 * groundHalf,
    );
  }

  @override
  Widget build(BuildContext context) {
    final progress = ref.watch(routeProgressProvider);
    ref.listen(routeProgressProvider, (_, p) {
      if (p != null) _me.update(p.meters, _now);
    });
    final others = ref.watch(courseRidersProvider);
    final justRide = ref.watch(worldJustRideProvider);
    if (progress == null) return const RouteMapTile();

    if (_path == null) _me.update(progress.meters, _now);
    // Meshes and materials need the engine's resources; the HUD does not,
    // so it is up from the start.
    if (_ready) {
      _syncCourse(progress);
      _syncOthers(others);
    }

    final surface = Theme.of(context).colorScheme.surface;
    final profile = progress.course.stage(progress.stage).elevation;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(builder: (context, box) {
        const pad = 8.0, gap = 6.0, profileHeight = 84.0;
        final bottom =
            profile == null || justRide ? pad : profileHeight + 2 * pad;
        // Metrics fill the height above the profile, within reason: 5.75
        // units of rows (power 1.5, three rows of two 1, ERG 1.25).
        final unit =
            ((box.maxHeight - bottom - pad - 4 * gap) / 5.75).clamp(40.0, 72.0);
        Widget tile(TileKind k, double units) =>
            SizedBox(height: unit * units, child: DashboardTile(kind: k));
        Widget pair(TileKind a, TileKind b) => Row(children: [
              Expanded(child: tile(a, 1)),
              const SizedBox(width: gap),
              Expanded(child: tile(b, 1)),
            ]);
        // Narrow: no room for the map beside the metrics; its label stays.
        final showMap = box.maxWidth >= 640;
        final controls = Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Row(mainAxisSize: MainAxisSize.min, children: [
              if (!justRide) const GroupRideButton(),
              if (!justRide) const _HeadlightButton(),
              const _JustRideButton(),
            ]),
            const SizedBox(height: 8),
            const _GearReadout(),
          ],
        );
        return Stack(children: [
          Positioned.fill(
            // Built off the UI thread behind a card saying what is going on;
            // shown once the road and ground are in and shaders compiled
            // (in slices, so the app keeps answering meanwhile).
            child: _ready && _built
                ? SceneView(_scene,
                    cameraBuilder: _camera,
                    onTick: _tick,
                    maxFrameRate: 60,
                    warmUp: true,
                    revealMinDuration: const Duration(milliseconds: 300),
                    loadingBuilder: (_, __) =>
                        const _WorldLoading('Getting the world ready…'))
                : _WorldLoading(_status),
          ),
          // Bottom-right corner, sitting just above the climb profile. Narrow,
          // it goes in the right-hand column under the group standings.
          if (_ready && _built && (showMap || justRide))
            Positioned(right: pad, bottom: bottom, child: controls),
          // Just ride: only the gear readout stays.
          if (!justRide) ...[
            if (_ready && _built && _sceneryLoading)
              Positioned(
                left: 0,
                right: 0,
                bottom: bottom + pad,
                child: const Center(child: _SceneryChip()),
              ),
            Positioned(
              top: pad,
              left: pad,
              width: (box.maxWidth * 0.24).clamp(190.0, 280.0),
              child: Column(children: [
                for (final (i, row) in [
                  tile(TileKind.powerAvg, 1.5),
                  pair(TileKind.cadence, TileKind.speed),
                  pair(TileKind.heartRate, TileKind.distance),
                  pair(TileKind.time, TileKind.energy),
                  tile(TileKind.ergTarget, 1.25),
                ].indexed) ...[
                  if (i > 0) const SizedBox(height: gap),
                  row,
                ],
              ]),
            ),
            if (showMap)
              Positioned(
                top: pad,
                right: pad,
                width: (box.maxWidth * 0.3).clamp(220.0, 380.0),
                height: (box.maxHeight * 0.4).clamp(160.0, 300.0),
                child: const RouteMapTile(elevation: MapElevation.none),
              )
            else
              // Label, then the group standings (scrolling in whatever room
              // is left), then the controls, kept clear of the profile.
              Positioned(
                top: pad,
                right: pad,
                bottom: bottom,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                  ConstrainedBox(
                    constraints:
                        BoxConstraints(maxWidth: box.maxWidth * 0.4),
                    child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: surface.withValues(alpha: 0.9),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Padding(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      child: Text(
                          RouteMapTile.label(
                              progress, ref.watch(rideUnitsProvider)),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis),
                    ),
                  )),
                  Expanded(
                    child: ConstrainedBox(
                      constraints:
                          BoxConstraints(maxWidth: box.maxWidth * 0.4),
                      child: const Align(
                        alignment: Alignment.topRight,
                        child: SingleChildScrollView(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: GroupStandings(),
                        ),
                      ),
                    ),
                  ),
                  if (_ready && _built) controls,
                ]),
              ),
            if (profile != null)
              Positioned(
                left: pad,
                right: pad,
                bottom: pad,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: surface.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    // You, and the others in their bike colours, on the stage.
                    child: ElevationChart(
                      profile: profile,
                      height: profileHeight,
                      riderMeters: progress.stageMeters,
                      markers: [
                        for (final o in others)
                          (
                            o.meters - progress.course.stageStart(progress.stage),
                            o.color
                          ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ]);
      }),
    );
  }
}
