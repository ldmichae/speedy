import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'headlight_controller.dart';
import 'navigation.dart';
import 'recorder_controller.dart';
import 'ride_session.dart';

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
}

final rideCommandsProvider = Provider(RideCommands.new);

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
