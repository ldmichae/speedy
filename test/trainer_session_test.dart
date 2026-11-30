import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_cycling/core/models.dart';
import 'package:indoor_cycling/devices/simulated/simulated_trainer.dart'
    show nextSpeedKph;
import 'package:indoor_cycling/devices/trainer.dart';
import 'package:indoor_cycling/devices/trainer_session.dart';

class FakeTrainer implements Trainer {
  final dataIn = StreamController<BikeData>.broadcast();
  final statusIn = StreamController<TrainerStatus>.broadcast();
  final targets = <int>[];
  bool connected = false;
  bool disposed = false;
  Object? failTargetWith;

  @override
  String get name => 'Fake';
  @override
  Stream<BikeData> get data => dataIn.stream;
  @override
  Stream<TrainerStatus> get status => statusIn.stream;
  @override
  Future<void> connect() async => connected = true;
  @override
  Future<void> disconnect() async => connected = false;
  @override
  Future<void> setTargetPower(int watts) async {
    if (failTargetWith != null) throw failTargetWith!;
    targets.add(watts);
  }

  @override
  Future<void> setSimulation({
    required double gradePercent,
    double windMps = 0,
    double crr = 0.004,
    double cw = 0.51,
  }) async {}
  @override
  Future<void> dispose() async => disposed = true;
}

Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  test('readings carry a 3 s rolling average, timed by the injected clock',
      () async {
    final trainer = FakeTrainer();
    var t = Duration.zero;
    final session = TrainerSession(trainer, now: () => t);
    final out = <Reading>[];
    session.readings.listen(out.add);

    for (final (sec, watts) in [(0, 100), (1, 200), (2, 300), (6, 400)]) {
      t = Duration(seconds: sec);
      trainer.dataIn.add(BikeData(powerWatts: watts));
      await settle();
    }

    expect(out.map((r) => r.smoothedPower), [100, 150, 200, 400]);
    expect(out.last.data.powerWatts, 400);
    await session.dispose();
  });

  test('a packet without power has no smoothed value and keeps the window',
      () async {
    final trainer = FakeTrainer();
    final session = TrainerSession(trainer, now: () => Duration.zero);
    final out = <Reading>[];
    session.readings.listen(out.add);

    trainer.dataIn.add(const BikeData(cadenceRpm: 90));
    await settle();

    expect(out.single.smoothedPower, isNull);
    expect(out.single.data.cadenceRpm, 90);
    await session.dispose();
  });

  test('setTarget clamps to 0..1500 before reaching the trainer', () async {
    final trainer = FakeTrainer();
    final session = TrainerSession(trainer);

    await session.setTarget(-20);
    await session.setTarget(250);
    await session.setTarget(9000);

    expect(trainer.targets, [0, 250, 1500]);
    await session.dispose();
  });

  test('a failing trainer surfaces the error to the caller', () async {
    final trainer = FakeTrainer()..failTargetWith = StateError('nope');
    final session = TrainerSession(trainer);

    await expectLater(session.setTarget(100), throwsA(isA<StateError>()));
    await session.dispose();
  });

  group('on a simulated road', () {
    late FakeTrainer trainer;
    late TrainerSession session;
    late List<Reading> out;
    var t = Duration.zero;
    double? kg;
    int? strap;

    setUp(() {
      trainer = FakeTrainer();
      t = Duration.zero;
      kg = null;
      strap = null;
      session = TrainerSession(trainer,
          now: () => t, riderKg: () => kg, strapBpm: () => strap);
      out = [];
      session.readings.listen(out.add);
    });
    tearDown(() => session.dispose());

    Future<double?> ride(int atSeconds, {int watts = 200, double kph = 5}) async {
      t = Duration(seconds: atSeconds);
      trainer.dataIn.add(BikeData(powerWatts: watts, speedKph: kph));
      await settle();
      return out.last.data.speedKph;
    }

    test('speed comes from power, grade and momentum, not the trainer',
        () async {
      await session.setSimulation(0);
      expect(await ride(0, kph: 30), 0); // from rest; flywheel speed ignored
      final after1 = await ride(1, kph: 30);
      expect(after1, nextSpeedKph(0, 200, 0, 1));
      expect(await ride(2), nextSpeedKph(after1!, 200, 0, 1));
    });

    test('a gear changes resistance, not the road speed is ridden on',
        () async {
      await session.setSimulation(0, gearGrade: 3);
      await ride(0);
      expect(await ride(1), nextSpeedKph(0, 200, 0, 1));
    });

    test('a long gap is ridden as at most two seconds', () async {
      await session.setSimulation(2);
      await ride(0);
      expect(await ride(60), nextSpeedKph(0, 200, 2, 2));
    });

    test('rider weight plus 10 kg is the mass on the road', () async {
      kg = 60;
      await session.setSimulation(6);
      await ride(0);
      final light = await ride(1);
      expect(light, nextSpeedKph(0, 200, 6, 1, massKg: 70));
      expect(light, greaterThan(nextSpeedKph(0, 200, 6, 1)));
    });

    test('ERG rides on the flat; a strap beats its heart rate', () async {
      await session.setTarget(150);
      strap = 140;
      await ride(0, kph: 40);
      expect(await ride(1, kph: 40), nextSpeedKph(0, 200, 0, 1));
      expect(out.last.data.heartRate, 140);
    });

    test('without power the trainer speed stands', () async {
      trainer.dataIn.add(const BikeData(speedKph: 22));
      await settle();
      expect(out.last.data.speedKph, 22);
    });
  });

  test('connect delegates, status passes through, dispose releases', () async {
    final trainer = FakeTrainer();
    final session = TrainerSession(trainer);
    final statuses = <TrainerStatus>[];
    session.status.listen(statuses.add);

    await session.connect();
    trainer.statusIn.add(TrainerStatus.connected);
    await settle();
    expect(trainer.connected, isTrue);
    expect(statuses, [TrainerStatus.connected]);
    expect(session.name, 'Fake');

    await session.dispose();
    expect(trainer.disposed, isTrue);
  });
}
