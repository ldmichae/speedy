import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'headlight_controller.dart';
import 'navigation.dart';
import 'recorder_controller.dart';
import 'ride_session.dart';
import 'ride_view_controller.dart';
import 'world_view.dart' show worldJustRideProvider;

/// What the rider can do on the ride screen without touching it. The keyboard
/// uses it today; any other control can too.
class RideCommands {
  RideCommands(this._ref);
  final Ref _ref;

  /// The dashboard stays alive behind the other pages in the dock, so its
  /// keys must not act while one of them is open.
  bool get onRidePage => _ref.read(pageProvider) == AppPage.ride;

  /// Records, pauses or resumes.
  void toggleRecording() => _ref.read(recorderProvider.notifier).toggle();

  /// Switches the World view's bike headlight on or off.
  void toggleHeadlight() => _ref.read(headlightProvider.notifier).toggle();

  /// Harder or easier: see [RideSession.nudge].
  void nudge(int watts) => _ref.read(rideSessionProvider.notifier).nudge(watts);

  /// The next larger (positive [dir]) or smaller ERG step, stopping at the
  /// ends. Returns the new step.
  int stepErg(int dir) {
    final s = _ref.read(ergStepProvider.notifier);
    final i = (ergSteps.indexOf(s.state) + dir).clamp(0, ergSteps.length - 1);
    return s.state = ergSteps[i];
  }

  /// The next (positive [dir]) or previous ride view, wrapping around.
  void cycleView(int dir) {
    const views = RideView.values;
    final i = _ref.read(rideViewProvider).index + dir;
    _ref.read(rideViewProvider.notifier).set(views[i % views.length]);
  }

  /// ERG to the road or back; false if it can't switch now (see
  /// [RideSession.setRoad]).
  bool toggleRoad() {
    final road = _ref.read(rideSessionProvider).road;
    _ref.read(rideSessionProvider.notifier).setRoad(!road);
    return _ref.read(rideSessionProvider).road != road;
  }

  /// Just ride on or off; false outside the World view, where it shows.
  bool toggleJustRide() {
    if (_ref.read(rideViewProvider) != RideView.world) return false;
    _ref.read(worldJustRideProvider.notifier).toggle();
    return true;
  }
}

final rideCommandsProvider = Provider(RideCommands.new);

/// How far the ERG tile's buttons and the shifter paddles move the target.
const ergSteps = [5, 10, 25];
final ergStepProvider = StateProvider<int>((ref) => ergSteps.first);

/// Holds focus on the ride screen, for the keyboard and controller buttons.
/// Never a stop for the arrows or Tab: it spans the screen, so it would sit
/// between buttons (it caught the view switch halfway across).
final rideFocusProvider = Provider((ref) {
  final node = FocusNode(debugLabel: 'ride screen', skipTraversal: true);
  ref.onDispose(node.dispose);
  return node;
});

/// The big Record / Pause / Resume button: where a controller starts out
/// whenever no ride is being recorded, so it can reach Record or Stop.
final recordButtonFocusProvider = Provider((ref) {
  final node = FocusNode(debugLabel: 'record button');
  ref.onDispose(node.dispose);
  return node;
});

/// Space records, pauses or resumes; the arrow keys move the target by 5 W
/// (25 W with Shift), or shift one gear on a simulated route. [onTop] says
/// whether the screen is the one on top, not under a dialog or a pushed screen.
Map<ShortcutActivator, VoidCallback> rideShortcuts(
    RideCommands c, bool Function() onTop) {
  VoidCallback guarded(VoidCallback f) => () {
        if (onTop() && c.onRidePage) f();
      };
  return {
    const SingleActivator(LogicalKeyboardKey.space):
        guarded(c.toggleRecording),
    const SingleActivator(LogicalKeyboardKey.arrowUp):
        guarded(() => c.nudge(5)),
    const SingleActivator(LogicalKeyboardKey.arrowDown):
        guarded(() => c.nudge(-5)),
    const SingleActivator(LogicalKeyboardKey.arrowUp, shift: true):
        guarded(() => c.nudge(25)),
    const SingleActivator(LogicalKeyboardKey.arrowDown, shift: true):
        guarded(() => c.nudge(-25)),
  };
}
