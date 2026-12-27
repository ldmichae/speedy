import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_cycling/core/plan.dart';
import 'package:indoor_cycling/ui/dashboard_view.dart';
import 'package:indoor_cycling/ui/ride_session.dart';
import 'package:indoor_cycling/ui/history_screen.dart';
import 'package:indoor_cycling/ui/home_screen.dart';
import 'package:indoor_cycling/ui/navigation.dart';
import 'package:indoor_cycling/ui/plan_controller.dart';
import 'package:indoor_cycling/ui/plan_screen.dart';
import 'package:indoor_cycling/ui/recorder_controller.dart';
import 'package:indoor_cycling/ui/recording_panel.dart' show WorkoutBar;
import 'package:indoor_cycling/ui/ride_history_provider.dart';
import 'package:indoor_cycling/ui/trainer_controller.dart';
import 'package:indoor_cycling/ui/controller_buttons.dart';
import 'package:indoor_cycling/ui/ride_commands.dart';
import 'package:indoor_cycling/ui/ride_view_controller.dart';
import 'package:indoor_cycling/core/ride_recording.dart';
import 'package:indoor_cycling/devices/zwift/zwift_controller.dart';
import 'package:indoor_cycling/devices/trainer.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/in_memory_ble_transport.dart';
import 'fakes/in_memory_json_store.dart';
import 'fakes/stored_prefs.dart';

/// A trainer that is simply "connected": no timers, nothing to dispose.
class _ConnectedTrainer extends TrainerController {
  @override
  TrainerState build() =>
      const TrainerState(status: TrainerStatus.connected, deviceName: 'Test trainer');
}

void main() {
  late ProviderContainer container;

  Future<void> open(WidgetTester t, Size size,
      {bool expanded = true, bool connected = false, bool prank = false}) async {
    final prefs = await storedPrefs(
        {'dockExpanded': expanded, if (!prank) 'prankShown': true});
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    container = ProviderContainer(overrides: [
      prefs,
      bleTransportProvider.overrideWithValue(InMemoryBleTransport()),
      if (connected) trainerControllerProvider.overrideWith(_ConnectedTrainer.new),
      rideHistoryStoreProvider.overrideWithValue(InMemoryJsonStore()),
    ]);
    addTearDown(container.dispose);
    container.read(dockExpandedProvider); // load the stored choice
    await t.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: HomeScreen()),
    ));
    await t.pump(const Duration(milliseconds: 50));
  }

  testWidgets('wide windows get a dock with labels that collapses to icons',
      (t) async {
    await open(t, const Size(1300, 800));
    final rail = find.byType(NavigationRail);
    expect(rail, findsOneWidget);
    expect(t.widget<NavigationRail>(rail).extended, isTrue);
    expect(find.text('Indoor Cycling'), findsOneWidget);
    for (final p in AppPage.values) {
      expect(find.text(p.label), findsOneWidget);
    }

    await t.tap(find.byTooltip('Collapse menu'));
    await t.pumpAndSettle();
    expect(t.widget<NavigationRail>(rail).extended, isFalse);
    expect(find.text('Indoor Cycling'), findsNothing); // just icons now
    expect(t.getSize(rail).width, lessThanOrEqualTo(80));
    expect(find.byTooltip('Expand menu'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 50));
    expect((await SharedPreferences.getInstance()).getBool('dockExpanded'), isFalse);
  });

  testWidgets('a collapsed choice is remembered', (t) async {
    await open(t, const Size(1300, 800), expanded: false);
    await t.pumpAndSettle();
    expect(t.widget<NavigationRail>(find.byType(NavigationRail)).extended, isFalse);
  });

  testWidgets('the dock leads to each page, with no top bar on wide windows',
      (t) async {
    await open(t, const Size(1300, 800));
    expect(find.byType(AppBar), findsNothing);
    expect(find.text('Connect your trainer'), findsOneWidget);

    await t.tap(find.text('History'));
    await t.pumpAndSettle();
    expect(container.read(pageProvider), AppPage.history);
    expect(find.byType(HistoryScreen), findsOneWidget);

    await t.tap(find.text('Plans'));
    await t.pumpAndSettle();
    expect(find.byType(PlansScreen), findsOneWidget);
    expect(find.textContaining('No plans yet'), findsOneWidget);
  });

  testWidgets('narrow windows have no rail: a menu bar opens the dock as a drawer',
      (t) async {
    await open(t, const Size(500, 900));
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.widgetWithText(AppBar, 'Ride'), findsOneWidget);

    await t.tap(find.byTooltip('Open navigation menu'));
    await t.pumpAndSettle();
    expect(find.byType(NavigationDrawer), findsOneWidget);

    await t.tap(find.text('Plans'));
    await t.pumpAndSettle();
    expect(find.byType(NavigationDrawer), findsNothing); // closed again
    expect(find.widgetWithText(AppBar, 'Plans'), findsOneWidget);
    expect(find.byType(PlansScreen), findsOneWidget);
  });

  testWidgets('leaving the ride page keeps the dashboard alive; starting a plan returns to it',
      (t) async {
    await open(t, const Size(1400, 900), connected: true);
    expect(find.byType(DashboardView), findsOneWidget);

await t.sendKeyEvent(LogicalKeyboardKey.space); // Space records    expect(container.read(recorderProvider).status, RecStatus.recording);
    await t.tap(find.text('History'));
    await t.pump(const Duration(milliseconds: 300));
    // offstage, not rebuilt: its screen wake lock and layout survive
    expect(find.byType(DashboardView, skipOffstage: false), findsOneWidget);
    expect(find.byType(DashboardView), findsNothing);
await t.sendKeyEvent(LogicalKeyboardKey.space); // not while on History    expect(container.read(recorderProvider).status, RecStatus.recording);

    container.read(plansProvider.notifier).save(const Plan('P', [
      PlanBlock([PlanStep(600, 150)])
    ]));
    await t.tap(find.text('Plans'));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byTooltip('Start and record'));
    await t.pump();
    expect(container.read(pageProvider), AppPage.ride);
    expect(container.read(planRunProvider), isNotNull);
    expect(find.byType(DashboardView), findsOneWidget);

    container.read(rideSessionProvider.notifier).stopPlan();
    container.read(recorderProvider.notifier).discard();
  });

  testWidgets('the prank paywall pops on the first ride only and never blocks it',
      (t) async {
    await open(t, const Size(400, 700), connected: true, prank: true);
    final paywall = find.text('Your free pedalling trial has ended');
    RecStatus status() => container.read(recorderProvider).status;

    await t.tap(find.text('Record'));
    await t.pumpAndSettle();
    expect(paywall, findsOneWidget);
    expect(status(), RecStatus.recording);

    // A controller's A presses the focused button.
    pressControllerButton(ZwiftButton.a);
    await t.pumpAndSettle();
    expect(paywall, findsNothing);
    expect(find.textContaining('Just kidding'), findsOneWidget);
    expect(status(), RecStatus.recording);

    container.read(recorderProvider.notifier).pause();
    await t.pumpAndSettle();
    container.read(recorderProvider.notifier).resume();
    await t.pumpAndSettle();
    expect(paywall, findsNothing);
    container.read(recorderProvider.notifier).discard();

    // Once ever: not on the next ride, and remembered across restarts.
    container.read(recorderProvider.notifier).start();
    await t.pumpAndSettle();
    expect(paywall, findsNothing);
    expect((await SharedPreferences.getInstance()).getBool('prankShown'), isTrue);
    container.read(recorderProvider.notifier).discard();
  });

  testWidgets('devices can be paired from the dock mid-ride', (t) async {
    await open(t, const Size(1300, 800), connected: true);
    await t.tap(find.text('Devices'));
    await t.pumpAndSettle();
    expect(find.text('Test trainer'), findsOneWidget);
    expect(find.text('Connected'), findsOneWidget);
    expect(find.text('Disconnect'), findsOneWidget);
    expect(find.text('Find heart rate monitor'), findsOneWidget);
    expect(find.text('Find Zwift shifters'), findsOneWidget);
  });

  group('Zwift controller buttons', () {
    Future<void> press(WidgetTester t, ZwiftButton b) async {
      await pressControllerButton(b);
      await t.pumpAndSettle();
    }

    testWidgets('recording, they switch views, set the step and pause',
        (t) async {
      await open(t, const Size(1400, 900), connected: true);
      RideView view() => container.read(rideViewProvider);
      await press(t, ZwiftButton.a); // on the ride screen itself: records
      expect(container.read(recorderProvider).status, RecStatus.recording);

      expect(view(), RideView.dashboard);
      // (The World view needs a GPU, so wrapping is in ride_commands_test.)
      await press(t, ZwiftButton.right);
      expect(view(), RideView.chart);
      await press(t, ZwiftButton.left);
      expect(view(), RideView.dashboard);

      await press(t, ZwiftButton.up);
      await press(t, ZwiftButton.up);
      await press(t, ZwiftButton.up); // stops at the top
      expect(container.read(ergStepProvider), 25);
      expect(find.text('ERG step 25 W'), findsOneWidget);
      await press(t, ZwiftButton.down);
      expect(container.read(ergStepProvider), 10);

      await press(t, ZwiftButton.z);
      expect(container.read(rideSessionProvider).road, isTrue);
      await press(t, ZwiftButton.z);
      expect(container.read(rideSessionProvider).road, isFalse);

      await press(t, ZwiftButton.a);
      expect(container.read(recorderProvider).status, RecStatus.paused);
      container.read(recorderProvider.notifier).discard();
    });

    testWidgets('B goes to the menu, where they work like a D-pad', (t) async {
      await open(t, const Size(1400, 900), connected: true);
      await press(t, ZwiftButton.b);
      await press(t, ZwiftButton.down); // Ride -> Devices
      await press(t, ZwiftButton.a);
      expect(container.read(pageProvider), AppPage.devices);

      await press(t, ZwiftButton.up);
      await press(t, ZwiftButton.a);
      expect(container.read(pageProvider), AppPage.ride);
      // Back on the ride screen, not recording: the first press finds Record.
      await press(t, ZwiftButton.right);
      expect(container.read(recordButtonFocusProvider).hasPrimaryFocus, isTrue);
      expect(container.read(rideViewProvider), RideView.dashboard);
      await press(t, ZwiftButton.a);
      expect(container.read(recorderProvider).status, RecStatus.recording);
      // Recording, the buttons drive the ride.
      await press(t, ZwiftButton.right);
      expect(container.read(rideViewProvider), RideView.chart);
      container.read(recorderProvider.notifier).discard();
    });

    testWidgets('the ring says when they drive the ride', (t) async {
      await open(t, const Size(1400, 900), connected: true);
      final label = find.byKey(const Key('rideControls'));
      container.read(recorderProvider.notifier).start();
      await t.pumpAndSettle();
      expect(label, findsNothing); // no controller used yet

      // The ride content is kept, not rebuilt, as the label comes and goes.
      final content = t.element(find.byType(WorkoutBar));
      container.read(controllerInUseProvider.notifier).state = true;
      await t.pump();
      expect(label, findsOneWidget);
      expect(t.element(find.byType(WorkoutBar)), same(content));

      await press(t, ZwiftButton.b); // to the menu: a D-pad there
      expect(label, findsNothing);
      expect(t.element(find.byType(WorkoutBar)), same(content));
      container.read(rideFocusProvider).requestFocus();
      await t.pumpAndSettle();
      expect(label, findsOneWidget);

      // Recording with a ride button focused (Tab, say): no ring, and the
      // arrows move focus rather than switch views.
      container.read(recordButtonFocusProvider).requestFocus(); // Pause
      await t.pumpAndSettle();
      expect(label, findsNothing);
      await press(t, ZwiftButton.right);
      expect(container.read(rideViewProvider), RideView.dashboard);
      expect(container.read(recordButtonFocusProvider).hasPrimaryFocus, isFalse);
      container.read(rideFocusProvider).requestFocus();
      await t.pumpAndSettle();

      await t.pump(const Duration(seconds: 2)); // something to save
      await press(t, ZwiftButton.a); // paused: a D-pad from Resume
      expect(container.read(recorderProvider).status, RecStatus.paused);
      expect(label, findsNothing);
      container.read(recorderProvider.notifier).discard();
    });

    testWidgets('paused, they are a D-pad from Resume, so they reach Stop',
        (t) async {
      await open(t, const Size(1400, 900), connected: true);
      RecStatus status() => container.read(recorderProvider).status;
      await press(t, ZwiftButton.a);
      await t.pump(const Duration(seconds: 2)); // something to save
      await press(t, ZwiftButton.a);
      expect(status(), RecStatus.paused);

      await press(t, ZwiftButton.right); // to Stop, not the next view
      expect(container.read(rideViewProvider), RideView.dashboard);
      await press(t, ZwiftButton.a);
      expect(find.text('End ride?'), findsOneWidget);
      await press(t, ZwiftButton.b); // keep riding
      expect(find.text('End ride?'), findsNothing);

      // Back on Stop; left to Resume, where A rides on and the buttons drive
      // the ride again.
      expect(status(), RecStatus.paused);
      await press(t, ZwiftButton.left);
      await press(t, ZwiftButton.a);
      expect(status(), RecStatus.recording);
      await press(t, ZwiftButton.right);
      expect(container.read(rideViewProvider), RideView.chart);
      container.read(recorderProvider.notifier).discard();
    });

    testWidgets('paused with focus on the ride screen, a press finds Resume',
        (t) async {
      await open(t, const Size(1400, 900), connected: true);
      container.read(recorderProvider.notifier).start();
      await t.pump(const Duration(seconds: 2));
      container.read(recorderProvider.notifier).pause();
      await t.pumpAndSettle();
      container.read(rideFocusProvider).requestFocus(); // as after the menu
      await t.pump();

      await press(t, ZwiftButton.right); // onto Resume
      expect(container.read(recordButtonFocusProvider).hasPrimaryFocus, isTrue);
      await press(t, ZwiftButton.right); // then Stop
      await press(t, ZwiftButton.a);
      expect(find.text('End ride?'), findsOneWidget);
      await press(t, ZwiftButton.b);
      expect(container.read(rideViewProvider), RideView.dashboard);
      container.read(recorderProvider.notifier).discard();
    });

    testWidgets('B cancels a dialog over the ride', (t) async {
      await open(t, const Size(1400, 900), connected: true);
      showDialog<void>(
          context: t.element(find.byType(DashboardView)),
          builder: (_) => const AlertDialog(content: Text('Hello')));
      await t.pumpAndSettle();
      await press(t, ZwiftButton.right); // not the ride's: views stay put
      expect(container.read(rideViewProvider), RideView.dashboard);
      await press(t, ZwiftButton.b);
      expect(find.text('Hello'), findsNothing);
      expect(container.read(pageProvider), AppPage.ride);
    });

    testWidgets('the arrows cross the whole view switch', (t) async {
      await open(t, const Size(1400, 900), connected: true);
      // In the view switch, not the dock.
      Finder segment(IconData icon) => find.descendant(
          of: find.byType(SegmentedButton<RideView>), matching: find.byIcon(icon));
      Focus.of(t.element(segment(Icons.dashboard_outlined))).requestFocus();
      await t.pump();
      for (final (next, icon) in [
        ('Chart', Icons.show_chart),
        ('Map', Icons.map_outlined),
        ('World', Icons.landscape_outlined),
      ]) {
        await press(t, ZwiftButton.right);
        expect(FocusManager.instance.primaryFocus,
            Focus.of(t.element(segment(icon))), reason: next);
      }
      // Then on along the same row, to Record.
      await press(t, ZwiftButton.right);
      expect(container.read(recordButtonFocusProvider).hasPrimaryFocus, isTrue);
    });
  });
}
