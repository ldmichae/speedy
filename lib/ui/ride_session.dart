import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../core/plan.dart';
import '../core/ride_recording.dart';
import '../core/ride_stats.dart';
import '../core/route.dart';
import '../core/tour.dart';
import '../devices/trainer_session.dart';
import 'recorder_controller.dart';
import 'tour_controller.dart';
import 'trainer_controller.dart';

/// Average power over the workout step being ridden; null outside a plan.
final lapPowerProvider = Provider<double?>((ref) {
  final plan = ref.watch(rideSessionProvider.select((s) => s.plan));
  if (plan == null) return null;
  final samples = ref.watch(recorderProvider.select((r) => r.samples));
  ref.watch(recorderProvider.select((r) => r.samples.length));
  return lapPower(plan, samples);
});

/// Average power of [samples] since [run]'s current step began.
double? lapPower(PlanRun run, List<RideSample> samples) {
  final i = run.step;
  if (i == null) return null;
  final start = run.origin + run.steps.endOf(i) - run.steps[i].seconds;
  return RideStats.of([for (final s in samples) if (s.t >= start) s]).avgPower;
}

/// A plan being ridden, in watts. It rides on the recording's clock, so
/// pausing (or losing the trainer, which pauses the recording) pauses it.
/// [origin] is the recording second the plan's second 0 falls on.
/// [nudges] are the rider's: (plan second, watts added from then on), oldest
/// first, so each one moves only the steps left when it was made.
class PlanRun {
  const PlanRun(this.name, this.steps, this.origin, this.elapsed,
      {this.nudges = const []});
  final String name;
  final List<PlanStep> steps;
  final int origin;
  final int elapsed;
  final List<(int, int)> nudges;

  int? get step => steps.indexAt(elapsed);

  /// The step being ridden sets no target: the rider is on gears.
  bool get free => step != null && steps[step!].free;

  /// Watts the rider's nudges add now.
  int get offset => offsetAt(elapsed);

  int offsetAt(num t) {
    var o = 0;
    for (final (at, w) in nudges) {
      if (at <= t) o = w;
    }
    return o;
  }

  /// The target sent at plan second [t]: the step, nudged, within what the
  /// trainer takes; null once finished.
  int? targetAt(int t) {
    final w = steps.wattsAt(t);
    return w == null ? null : TrainerSession.clampTarget(w + offsetAt(t));
  }

  /// Corner points (recording seconds, watts) for the chart: each nudge from
  /// when it was made, within the trainer's limits. Free steps as planned.
  List<(double, double)> outline() {
    final pts = <(double, double)>[];
    var t0 = 0;
    for (final s in steps) {
      final t1 = t0 + s.seconds, start = t0;
      double planned(int t) =>
          s.from + (s.to - s.from) * (t - start) / s.seconds;
      final cuts = [
        t0,
        for (final (at, _) in nudges)
          if (at > t0 && at < t1) at,
        t1,
      ];
      for (var i = 0; i + 1 < cuts.length; i++) {
        final a = cuts[i], b = cuts[i + 1];
        final o = s.free ? 0 : offsetAt(a);
        _clampedLine(pts, (origin + a * 1.0, planned(a) + o),
            (origin + b * 1.0, planned(b) + o));
      }
      t0 = t1;
    }
    return pts;
  }
}

/// Adds the line [p]–[q] to [pts] as the trainer rides it: flat where it
/// passes 0 W or the trainer's maximum, bending where it reaches them.
void _clampedLine(
    List<(double, double)> pts, (double, double) p, (double, double) q) {
  const hi = TrainerSession.maxTargetWatts * 1.0;
  final bends = [
    for (final edge in const [0.0, hi])
      if ((p.$2 - edge) * (q.$2 - edge) < 0)
        (p.$1 + (q.$1 - p.$1) * (edge - p.$2) / (q.$2 - p.$2), edge),
  ]..sort((x, y) => x.$1.compareTo(y.$1));
  pts
    ..add((p.$1, p.$2.clamp(0.0, hi)))
    ..addAll(bends)
    ..add((q.$1, q.$2.clamp(0.0, hi)));
}

/// A course being ridden (one route, or a tour). [origin] is the ride
/// distance (metres) at which the course's start line sits, so riding
/// mid-recording starts it at zero, or at the chosen stage of a tour.
/// With [simulate] the trainer applies the course's grade as resistance.
/// A [race] is always simulated: it ends once the course is no longer
/// ridden as a road (a plan started, the route stopped or replaced).
class RouteRun {
  const RouteRun(this.course, this.origin,
      {this.simulate = false, this.race = false})
      : assert(!race || simulate);
  final RideCourse course;
  final double origin;
  final bool simulate;
  final bool race;

  /// Where on the course the rider is at ride distance [rideMeters]: from
  /// the start line to the finish.
  double metersAt(double rideMeters) =>
      (rideMeters - origin).clamp(0.0, course.lengthMeters).toDouble();

  /// The grade to ride at [meters]: flat at the finish, and wherever
  /// elevation has not loaded yet.
  double gradeAt(double meters) =>
      meters >= course.lengthMeters ? 0.0 : (course.gradeAt(meters) ?? 0.0);
}

/// The Plan and the Route being ridden, if any, and whether the rider is on
/// a free ride: a flat simulated road with no route, for riding on gears.
class RideSessionState {
  /// A plan sets an ERG target and a road sets a grade: never both at once.
  RideSessionState({this.plan, this.route, this.freeRide = false})
      : assert(plan == null || !(freeRide || (route?.simulate ?? false)),
            'a plan and a simulated road cannot run together');
  final PlanRun? plan;
  final RouteRun? route;
  final bool freeRide;

  /// The trainer simulates a road (a route's grade, or flat on a free ride
  /// or a plan's free step) rather than holding an ERG target.
  bool get road =>
      freeRide || (route?.simulate ?? false) || (plan?.free ?? false);
}

/// Whether [course] has the heights to ride as a road: a tour rides flat
/// until a stage's elevation loads, a single route needs its own.
bool canSimulate(RideCourse course) =>
    course.stageCount > 1 || course.elevationAt(0) != null;

/// What a plan does on one recorder update: its next state (null once it
/// has ended; the ride goes on at the last target) and the target to send,
/// if one is due. [applied] is the last target sent, so a step is sent once.
/// A free step sends nothing; the rider's offset moves every other target.
({PlanRun? next, int? send}) tickPlan(PlanRun run,
    {required int recorderSeconds, required bool recording, int? applied}) {
  final elapsed = recorderSeconds - run.origin;
  final watts = run.targetAt(elapsed);
  if (watts == null) return (next: null, send: null);
  final next =
      PlanRun(run.name, run.steps, run.origin, elapsed, nudges: run.nudges);
  return (
    next: next,
    send: recording && !next.free && watts != applied ? watts : null,
  );
}

/// What a route does on one recorder update.
class RouteTick {
  const RouteTick(
      {required this.meters,
      required this.doneUpTo,
      this.completed = const [],
      this.prefetch,
      this.grade});

  /// How far along the course the rider is.
  final double meters;

  /// Tour stages before this index are ticked off (including [completed]).
  final int doneUpTo;

  /// Tour stages passed since the last tick.
  final List<int> completed;

  /// The tour whose elevation should be ready for [meters].
  final Tour? prefetch;

  /// Road grade to ride at, when the run is simulated.
  final double? grade;
}

/// Pure: where the rider is, which stages they passed, and what grade to
/// ride. Null while the recording is not running.
RouteTick? tickRoute(RouteRun run,
    {required double rideMeters,
    required bool recording,
    required int doneUpTo}) {
  if (!recording) return null;
  final c = run.course;
  final len = c.lengthMeters;
  final meters = run.metersAt(rideMeters);
  var done = doneUpTo;
  final completed = <int>[];
  if (c is Tour) {
    final upTo = meters >= len ? c.stageCount : c.stageAt(meters);
    for (var i = done; i < upTo; i++) {
      completed.add(i);
    }
    if (upTo > done) done = upTo;
  }
  return RouteTick(
    meters: meters,
    doneUpTo: done,
    completed: completed,
    prefetch: c is Tour ? c : null,
    grade: run.simulate ? run.gradeAt(meters) : null,
  );
}

final rideSessionProvider =
    NotifierProvider<RideSession, RideSessionState>(RideSession.new);

final planRunProvider = Provider<PlanRun?>(
    (ref) => ref.watch(rideSessionProvider.select((s) => s.plan)));

final routeRunProvider = Provider<RouteRun?>(
    (ref) => ref.watch(rideSessionProvider.select((s) => s.route)));

/// Where the rider is on the course being ridden.
class RouteProgress {
  const RouteProgress(this.course, this.meters, this.position);
  final RideCourse course;
  final double meters;
  final LatLng position;

  double get fraction =>
      course.lengthMeters == 0 ? 1 : meters / course.lengthMeters;
  bool get finished => meters >= course.lengthMeters;

  /// The stage you are in, and how far through / from the end of it.
  int get stage => course.stageAt(meters);
  double get stageMeters => meters - course.stageStart(stage);
  double get stageRemaining =>
      course.stageStart(stage) + course.stage(stage).lengthMeters - meters;
}

/// Null when no route is being ridden. Position follows distance ridden,
/// which the recorder already integrates from the trainer's speed; the
/// session's own tick ([tickRoute]) reads the same [RouteRun.metersAt].
final routeProgressProvider = Provider<RouteProgress?>((ref) {
  final run = ref.watch(routeRunProvider);
  if (run == null) return null;
  final m = run.metersAt(ref.watch(liveRideStatsProvider).distanceMeters);
  return RouteProgress(run.course, m, run.course.positionAt(m));
});

/// What owns the ERG target, if anything: the manual controls are locked.
enum TargetLock { plan, simulation }

final targetLockProvider = Provider<TargetLock?>((ref) {
  if (ref.watch(planRunProvider) != null) return TargetLock.plan;
  if (ref.watch(rideSessionProvider.select((s) => s.road))) {
    return TargetLock.simulation;
  }
  return null;
});

/// Owns the Plan and the Route being ridden, and is the one place that
/// decides what the trainer is told: the Plan's ERG target, or a simulated
/// Route's grade. A Plan and a simulation never run together; the other
/// kind of run may carry on beside either (a map under a Plan).
class RideSession extends Notifier<RideSessionState> {
  int? _applied; // last plan target sent
  int _doneUpTo = 0; // tour stages before this index are marked ridden
  double _from = 0, _at = 0; // where on the course this ride began, and is

  PlanRun? get _plan => state.plan;
  RouteRun? get _route => state.route;

  /// The grade the road rides at now: a simulated route's, else flat (a free
  /// ride, or a plan's free step with a map beside it).
  double get _roadGrade =>
      (_route?.simulate ?? false) ? _route!.gradeAt(_at) : 0;

  @override
  RideSessionState build() {
    ref.listen(recorderProvider, (prev, next) {
      if (next.status == RecStatus.idle) {
        return _stopAll(); // saved or discarded
      }
      if (prev?.status != RecStatus.recording) _applied = null; // resumed
      _syncPlan();
    });
    // Where the rider is on the course follows the distance ridden, and
    // nothing else: a new distance is the one thing that moves them on.
    // Just after, not during: the new distance can arrive while another
    // provider is building, and syncing writes to tours and the trainer.
    ref.listen(liveRideStatsProvider.select((s) => s.distanceMeters),
        (_, __) => Future.microtask(_syncRoute));
    // A trainer that reconnected came back in ERG: put it back on the road
    // at once, even while paused, so the gears work.
    ref.listen(trainerControllerProvider.select((t) => t.simulating),
        (_, simulating) {
      if (!simulating && state.road) {
        ref.read(trainerControllerProvider.notifier).setGrade(_roadGrade);
      }
    });
    // A tour being ridden gains elevation as stages load: use the new copy.
    ref.listen(toursProvider, (_, next) {
      final r = _route, c = r?.course;
      if (r == null || c is! Tour) return;
      final fresh = next.valueOrNull?.where((t) => t.id == c.id).firstOrNull;
      if (fresh != null && fresh.stageCount >= c.stageCount) {
        state = RideSessionState(
            plan: _plan,
            route: RouteRun(fresh.throughStage(c.stageCount - 1), r.origin,
                simulate: r.simulate, race: r.race));
      }
    });
    return RideSessionState();
  }

  /// Starts recording (or resumes it) and rides [plan]; [ftp] is needed for
  /// a percent plan, which does nothing without one. A plan owns the target,
  /// so it ends any simulation.
  void startPlan(Plan plan, int? ftp) {
    if (!plan.canRide(ftp)) return;
    endSimulation();
    if (state.freeRide) {
      state = RideSessionState(route: _route);
      _leaveSim();
    }
    ref.read(recorderProvider.notifier).startOrResume();
    _applied = null;
    state = RideSessionState(
        plan: PlanRun(plan.name, plan.resolve(ftp),
            ref.read(recorderProvider).elapsed.inSeconds, 0),
        route: _route);
    _syncPlan();
  }

  /// Jumps to the start of the next step; ends the plan after the last one.
  void skipPlanStep() {
    final r = _plan;
    final i = r?.step;
    if (r == null || i == null) return;
    state = RideSessionState(
        plan: PlanRun(
            r.name, r.steps, r.origin - (r.steps.endOf(i) - r.elapsed), r.elapsed,
            nudges: r.nudges),
        route: _route);
    _syncPlan();
  }

  /// Ends the plan. Leaving a free step goes back to ERG at the last target.
  void stopPlan() {
    final wasFree = _plan?.free ?? false;
    state = RideSessionState(route: _route, freeRide: state.freeRide);
    if (wasFree) _leaveSim();
  }

  /// Starts recording (or resumes it) and puts the rider at the start of
  /// [course], or of [stage] for a tour (the ride ends with that stage; see
  /// [continueTour]), or [at] metres into the course. A tour stage left
  /// partway last time (see [_saveResume]) picks up where it stopped.
  /// [simulate] takes the target from any plan; where elevation is not
  /// loaded yet it rides flat.
  void startRoute(RideCourse course,
      {bool simulate = false, bool race = false, int stage = 0, double? at}) {
    if (course is Tour && at == null && course.resumeStage == stage) {
      at = course.resumeAt;
    }
    final from = at ?? course.stageStart(stage);
    stage = course.stageAt(from);
    final sim = (simulate || race) && canSimulate(course);
    if (sim) stopPlan();
    // The route now says what the trainer does; off the free ride's flat.
    if (state.freeRide && !sim) {
      state = RideSessionState(plan: _plan);
      _leaveSim();
    }
    ref.read(recorderProvider.notifier).startOrResume();
    _doneUpTo = stage;
    _from = _at = from;
    state = RideSessionState(
        plan: _plan,
        route: RouteRun(
            course is Tour ? course.throughStage(stage) : course,
            ref.read(liveRideStatsProvider).distanceMeters - from,
            simulate: sim,
            race: race && sim));
    _syncRoute();
  }

  /// Adds the tour's next stage to the end of the one just finished. It
  /// starts where the rider is now, so riding on while asked skips nothing.
  void continueTour() {
    final r = _route, c = r?.course;
    if (r == null || c is! Tour) return;
    final full = ref.read(toursProvider.notifier).byId(c.id);
    if (full == null || full.stageCount <= c.stageCount) return;
    state = RideSessionState(
        plan: _plan,
        route: RouteRun(
            full.throughStage(c.stageCount),
            ref.read(liveRideStatsProvider).distanceMeters - c.lengthMeters,
            simulate: r.simulate, race: r.race));
    _syncRoute();
  }

  /// Switches between ERG, where the trainer holds the target, and the road,
  /// where it simulates the grade: the route's, or flat with no route (a
  /// free ride). Not while a plan sets the target or in a race, and not onto the road on
  /// a route with no heights yet.
  void setRoad(bool road) {
    if (_plan != null || road == state.road || (_route?.race ?? false)) return;
    final r = _route;
    final trainer = ref.read(trainerControllerProvider.notifier);
    if (!road) {
      if (r != null) return endSimulation();
      state = RideSessionState();
      return _leaveSim();
    }
    if (r == null) {
      state = RideSessionState(freeRide: true);
    } else if (canSimulate(r.course)) {
      state = RideSessionState(
          route: RouteRun(r.course, r.origin, simulate: true));
    } else {
      return;
    }
    // At once, even while paused (route ticks only come while recording).
    trainer.setGrade(_roadGrade);
  }

  /// Harder (positive) or easier: a gear on the road or a plan's free step;
  /// under a plan, [watts] more on every step left (see [PlanRun.offset]);
  /// else the ERG target by [watts]. Every control that moves the effort
  /// comes through here: keys, shifters, the ERG tile.
  void nudge(int watts) {
    final trainer = ref.read(trainerControllerProvider.notifier);
    final p = _plan;
    if (p != null && !p.free) {
      // No further than the trainer takes now, so the offset shown is felt.
      final planned = p.steps.wattsAt(p.elapsed) ?? 0;
      final o = (p.offset + watts)
          .clamp(-planned, TrainerSession.maxTargetWatts - planned);
      if (o == p.offset) return;
      state = RideSessionState(
          plan: PlanRun(p.name, p.steps, p.origin, p.elapsed, nudges: [
            for (final n in p.nudges)
              if (n.$1 < p.elapsed) n,
            (p.elapsed, o),
          ]),
          route: _route);
      return _syncPlan();
    }
    state.road ? trainer.shift(watts.sign) : trainer.adjustTarget(watts);
  }

  /// Back to ERG at the last target; the route and map carry on.
  void endSimulation() {
    final r = _route;
    if (r == null || !r.simulate) return;
    state = RideSessionState(plan: _plan, route: RouteRun(r.course, r.origin));
    _leaveSim();
  }

  void stopRoute() {
    _saveResume();
    final wasSim = _route?.simulate ?? false;
    state = RideSessionState(plan: _plan);
    if (wasSim) _leaveSim();
  }

  void _stopAll() {
    stopPlan();
    stopRoute();
  }

  void _leaveSim() {
    final t = ref.read(trainerControllerProvider.notifier);
    t.setTarget(ref.read(trainerControllerProvider).targetWatts);
  }

  void _syncPlan() {
    final r = _plan;
    if (r == null) return;
    final rec = ref.read(recorderProvider);
    final t = tickPlan(r,
        recorderSeconds: rec.elapsed.inSeconds,
        recording: rec.status == RecStatus.recording,
        applied: _applied);
    if (t.next == null) return stopPlan(); // the ride goes on at the last target
    state = RideSessionState(plan: t.next, route: _route);
    if (t.next!.free) {
      _applied = null; // so the next targeted step is sent on leaving
      // A flat road on gears, at once even while paused (a reconnect is
      // handled by the listener in [build], as for any road).
      if (!ref.read(trainerControllerProvider).simulating) {
        ref.read(trainerControllerProvider.notifier).setGrade(0);
      }
      return;
    }
    if (t.send != null) {
      _applied = t.send;
      ref.read(trainerControllerProvider.notifier).setTarget(t.send!);
    }
  }

  void _syncRoute() {
    final r = _route;
    if (r == null) return;
    final t = tickRoute(r,
        rideMeters: ref.read(liveRideStatsProvider).distanceMeters,
        recording: ref.read(recorderProvider).status == RecStatus.recording,
        doneUpTo: _doneUpTo);
    if (t == null) return;
    _doneUpTo = t.doneUpTo;
    _at = t.meters;
    for (final i in t.completed) {
      _complete(r.course as Tour, i);
    }
    if (t.prefetch != null) {
      // The whole tour, so the next stage is ready if the rider rides on.
      final full = ref.read(toursProvider.notifier).byId(t.prefetch!.id);
      ref
          .read(tourElevationProvider.notifier)
          .prefetch(full ?? t.prefetch!, t.meters);
    }
    if (t.grade != null) {
      ref.read(trainerControllerProvider.notifier).setGrade(t.grade!);
    }
  }

  /// A tour ride that stopped partway through a stage is picked up there
  /// next time; one that ended at a stage's finish clears the point. A ride
  /// that went nowhere leaves any earlier point alone.
  void _saveResume() {
    final c = _route?.course;
    if (c is! Tour || _at <= _from) return;
    final mid = _at < c.lengthMeters ? _at : null;
    ref
        .read(toursProvider.notifier)
        .setResume(c.id, mid)
        .catchError((_) {}); // losing a resume point is not worth an error
  }

  /// Ticks a stage off. If the write fails, the stage is tried again on the
  /// next update rather than lost.
  Future<void> _complete(Tour tour, int index) async {
    try {
      await ref.read(toursProvider.notifier).markCompleted(tour.id, index);
    } catch (_) {
      if (index < _doneUpTo) _doneUpTo = index;
    }
  }
}
