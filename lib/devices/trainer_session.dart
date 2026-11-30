import 'dart:async';
import 'dart:math';

import '../core/models.dart';
import '../core/smoothing.dart';
import 'simulated/simulated_trainer.dart' show nextSpeedKph;
import 'trainer.dart';

/// One trainer reading as the rider sees it, plus the signal derived from it.
class Reading {
  const Reading(this.data, this.smoothedPower);
  final BikeData data;

  /// Rolling 3 s average; null if this packet carried no power.
  final double? smoothedPower;
}

/// A live connection to one [Trainer]: connect it, send ERG targets or a
/// road, and get [Reading]s as the rider sees them. Owns the clock, so
/// callers never see raw timing; [now] is injectable for tests.
///
/// Each reading gets power smoothed; speed from power, rider mass, the road's
/// grade (flat in ERG) and momentum, as in Zwift (the flywheel's speed reads
/// high and would let virtual gears change it); and the heart rate of a strap, if [strapBpm]
/// has one, over the trainer's own. [riderKg] sets the mass on the road.
class TrainerSession {
  TrainerSession(this.trainer,
      {Duration Function()? now, double? Function()? riderKg, int? Function()? strapBpm})
      : _riderKg = riderKg ?? (() => null),
        _strapBpm = strapBpm ?? (() => null) {
    final clock = Stopwatch()..start();
    _now = now ?? (() => clock.elapsed);
    _dataSub = trainer.data.listen(_onData);
  }

  static const maxTargetWatts = 1500;
  static int clampTarget(int watts) => watts.clamp(0, maxTargetWatts).toInt();

  /// Steepest grades sent to the trainer; real units cap near these anyway.
  static const maxGrade = 15.0, minGrade = -10.0;
  static double clampGrade(double g) => g.clamp(minGrade, maxGrade).toDouble();

  /// Longest gap in readings ridden as one step, so a dropout doesn't jump
  /// the rider down the road.
  static const maxStep = Duration(seconds: 2);

  final Trainer trainer;
  final double? Function() _riderKg;
  final int? Function() _strapBpm;
  late final Duration Function() _now;
  final _smoother = PowerSmoother();
  final _readings = StreamController<Reading>.broadcast();
  late final StreamSubscription<BikeData> _dataSub;

  double _roadGrade = 0; // flat in ERG
  double? _roadKph; // speed on the road; null until power arrives
  Duration? _lastAt;
  int? _lastWatts;

  String get name => trainer.name;
  Stream<TrainerStatus> get status => trainer.status;
  Stream<Reading> get readings => _readings.stream;

  Future<void> connect() => trainer.connect();

  /// Holds [watts] (clamped to 0..[maxTargetWatts]) in ERG mode.
  Future<void> setTarget(int watts) {
    _roadGrade = 0; // ERG rides on the flat; momentum carries over
    return trainer.setTargetPower(clampTarget(watts));
  }

  /// Simulates a road of [gradePercent]; [gearGrade] (a virtual gear) is
  /// added to what the trainer resists with, not to the road the rider's
  /// speed is worked out on. The sum is clamped to a rideable range.
  Future<void> setSimulation(double gradePercent, {double gearGrade = 0}) {
    _roadGrade = gradePercent;
    return trainer.setSimulation(
        gradePercent: clampGrade(gradePercent + gearGrade));
  }

  void _onData(BikeData d) {
    final now = _now();
    final p = d.powerWatts;
    final watts = p ?? _lastWatts;
    _lastWatts = p;
    final grade = _roadGrade;
    var speed = d.speedKph;
    if (watts == null) {
      _roadKph = null; // no power meter: the trainer's speed is all there is
    } else {
      final last = _lastAt;
      final dt = _roadKph == null || last == null
          ? 0.0
          : min((now - last).inMicroseconds, maxStep.inMicroseconds) / 1e6;
      final kg = _riderKg();
      speed = _roadKph = nextSpeedKph(_roadKph ?? 0, watts, grade, dt,
          massKg: kg == null ? 85 : kg + 10); // + bike and kit
    }
    _lastAt = now;
    final strap = _strapBpm();
    final data = strap == null && speed == d.speedKph
        ? d
        : BikeData(
            powerWatts: d.powerWatts,
            cadenceRpm: d.cadenceRpm,
            speedKph: speed,
            heartRate: strap ?? d.heartRate,
            resistanceLevel: d.resistanceLevel,
            distanceMeters: d.distanceMeters,
            elapsedSeconds: d.elapsedSeconds,
          );
    _readings.add(Reading(data, p == null ? null : _smoother.add(p, now)));
  }

  Future<void> dispose() async {
    await _dataSub.cancel();
    await _readings.close();
    try {
      await trainer.dispose();
    } catch (_) {}
  }
}
