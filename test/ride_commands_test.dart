import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_cycling/core/plan.dart';
import 'package:indoor_cycling/core/ride_recording.dart';
import 'package:indoor_cycling/ui/navigation.dart';
import 'package:indoor_cycling/ui/recorder_controller.dart';
import 'package:indoor_cycling/ui/ride_commands.dart';
import 'package:indoor_cycling/ui/ride_session.dart';
import 'package:indoor_cycling/ui/trainer_controller.dart';
import 'package:indoor_cycling/ui/ride_view_controller.dart';
import 'package:indoor_cycling/ui/world_view.dart' show worldJustRideProvider;

import 'simulation_test.dart' show route;

void main() {
  late ProviderContainer c;
  late RideCommands cmd;
  setUp(() {
    c = ProviderContainer();
    addTearDown(c.dispose);
    cmd = c.read(rideCommandsProvider);
  });

  int target() => c.read(trainerControllerProvider).targetWatts;
  RecStatus status() => c.read(recorderProvider).status;

  test('toggleRecording starts, pauses and resumes', () {
    cmd.toggleRecording();
    expect(status(), RecStatus.recording);
    cmd.toggleRecording();
    expect(status(), RecStatus.paused);
    cmd.toggleRecording();
    expect(status(), RecStatus.recording);
    c.read(recorderProvider.notifier).discard();
  });

  test('nudge moves the target; under a plan, every step left', () {
    final before = target();
    cmd.nudge(5);
    expect(target(), before + 5);

    final s = c.read(rideSessionProvider.notifier);
    s.startPlan(
        const Plan('p', [
          PlanBlock([PlanStep(60, 150), PlanStep(60, 200)])
        ]),
        null);
    cmd.nudge(25);
    expect(target(), 175);
    s.skipPlanStep();
    expect(target(), 225);
    c.read(recorderProvider.notifier).discard();
  });

  test('a free plan step rides on gears, then back to ERG', () {
    final s = c.read(rideSessionProvider.notifier);
    int gear() => c.read(trainerControllerProvider).gear;
    s.startPlan(
        const Plan('p', [
          PlanBlock([PlanStep(60, 50, 50, true), PlanStep(60, 200)])
        ]),
        null);
    expect(c.read(trainerControllerProvider).simulating, isTrue);
    final g = gear();
    cmd.nudge(5);
    expect(gear(), g + 1);
    s.skipPlanStep();
    expect(c.read(trainerControllerProvider).simulating, isFalse);
    expect(target(), 200);
    c.read(recorderProvider.notifier).discard();
  });

  test('the arrows shift gears on a simulated route, else move the target',
      () async {
    int gear() => c.read(trainerControllerProvider).gear;
    final before = target();
    cmd.nudge(5);
    expect(target(), before + 5);
    expect(gear(), TrainerState.neutralGear);

    c.read(rideSessionProvider.notifier).startRoute(route, simulate: true);
    expect(c.read(targetLockProvider), TargetLock.simulation);
    await pumpEventQueue();
    cmd.nudge(25);
    cmd.nudge(5);
    cmd.nudge(-5);
    await pumpEventQueue();
    expect(gear(), TrainerState.neutralGear + 1);
    expect(target(), before + 5);
    c.read(recorderProvider.notifier).discard();
  });

  test('the keys act only on the ride page, on top', () {
    var onTop = true;
    final keys = rideShortcuts(cmd, () => onTop);
    final space = keys[const SingleActivator(LogicalKeyboardKey.space)]!;
    final up =
        keys[const SingleActivator(LogicalKeyboardKey.arrowUp, shift: true)]!;

    c.read(pageProvider.notifier).state = AppPage.ride;
    final before = target();
    up();
    expect(target(), before + 25);

    onTop = false; // under a dialog
    space();
    expect(status(), RecStatus.idle);

    onTop = true;
    c.read(pageProvider.notifier).state = AppPage.plans;
    space();
    expect(status(), RecStatus.idle);

    c.read(pageProvider.notifier).state = AppPage.ride;
    space();
    expect(status(), RecStatus.recording);
    c.read(recorderProvider.notifier).discard();
  });

  test('views wrap round; the ERG step stops at its ends', () {
    RideView view() => c.read(rideViewProvider);
    cmd.cycleView(-1);
    expect(view(), RideView.world);
    cmd.cycleView(1);
    expect(view(), RideView.dashboard);

    expect(cmd.stepErg(-1), 5);
    expect(cmd.stepErg(1), 10);
    expect(cmd.stepErg(1), 25);
    expect(cmd.stepErg(1), 25);
  });

  test('Just ride switches only in the World view', () {
    expect(cmd.toggleJustRide(), isFalse);
    c.read(rideViewProvider.notifier).set(RideView.world);
    final before = c.read(worldJustRideProvider);
    expect(cmd.toggleJustRide(), isTrue);
    expect(c.read(worldJustRideProvider), !before);
  });

  group('ERG or Road', () {
    RideSession session() => c.read(rideSessionProvider.notifier);
    bool road() => c.read(rideSessionProvider).road;

    test('with no route the road is a flat free ride, ridden on gears', () {
      session().setRoad(true);
      expect(road(), isTrue);
      expect(c.read(rideSessionProvider).freeRide, isTrue);
      expect(c.read(targetLockProvider), TargetLock.simulation);
      final before = target();
      cmd.nudge(5); // a gear now, not watts
      expect(target(), before);

      session().setRoad(false);
      expect(road(), isFalse);
      expect(c.read(targetLockProvider), isNull);
    });

    test('a trainer that fell back to ERG still shifts on the road', () {
      session().setRoad(true);
      int gear() => c.read(trainerControllerProvider).gear;
      // As a reconnecting trainer does: back in ERG, grade forgotten.
      c.read(trainerControllerProvider.notifier).setTarget(150);
      expect(c.read(trainerControllerProvider).simulating, isTrue,
          reason: 'the session puts it straight back on the road');
      final before = gear();
      cmd.nudge(5);
      expect(gear(), before + 1);
    });

    test('a route switches between its climbs and ERG mid-ride', () {
      session().startRoute(route, simulate: true);
      expect(road(), isTrue);
      session().setRoad(false);
      expect(road(), isFalse);
      expect(c.read(routeRunProvider), isNotNull); // the ride goes on
      session().setRoad(true);
      expect(c.read(routeRunProvider)!.simulate, isTrue);
      c.read(recorderProvider.notifier).discard();
    });

    test('a plan holds ERG, and ends a free ride', () {
      session().setRoad(true);
      session().startPlan(
          const Plan('p', [
            PlanBlock([PlanStep(60, 150)])
          ]),
          null);
      expect(road(), isFalse);
      session().setRoad(true); // the plan owns the target
      expect(road(), isFalse);
      c.read(recorderProvider.notifier).discard();
    });

    test('a trainer back in ERG while paused on the road is put back on it',
        () async {
      int gear() => c.read(trainerControllerProvider).gear;
      session().startRoute(route, simulate: true);
      await pumpEventQueue();
      c.read(recorderProvider.notifier).toggle(); // paused
      expect(status(), RecStatus.paused);
      // What a reconnect does: the trainer starts in ERG at the target.
      await c.read(trainerControllerProvider.notifier).setTarget(150);
      expect(c.read(trainerControllerProvider).simulating, isTrue);
      cmd.nudge(5);
      await pumpEventQueue();
      expect(gear(), TrainerState.neutralGear + 1);
      c.read(recorderProvider.notifier).discard();
    });

    test('a race stays on the road, and a plan started mid-race ends it', () {
      session().startRoute(route, race: true);
      expect(c.read(routeRunProvider)!.race, isTrue);
      session().setRoad(false);
      expect(road(), isTrue);

      session().startPlan(
          const Plan('p', [
            PlanBlock([PlanStep(60, 150)])
          ]),
          null);
      expect(c.read(routeRunProvider)!.race, isFalse);
      expect(road(), isFalse);
      c.read(recorderProvider.notifier).discard();
    });

    test('a route with no heights stays in ERG', () {
      session().startRoute(route.withElevation(null), simulate: true);
      expect(road(), isFalse);
      session().setRoad(true);
      expect(road(), isFalse);
      c.read(recorderProvider.notifier).discard();
    });
  });
}
