import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../devices/zwift/zwift_controller.dart';

/// A face button pressed on a Zwift controller, sent to whatever has focus.
/// The ride screen handles it (see DashboardView).
class ControllerButtonIntent extends Intent {
  const ControllerButtonIntent(this.button);
  final ZwiftButton button;
}

/// Moves focus into the app's menu (the dock, or the drawer on narrow
/// windows). HomeScreen handles it.
class OpenMenuIntent extends Intent {
  const OpenMenuIntent();
}

/// Runs [onPress] for a [ControllerButtonIntent] while [enabled] says so.
class ControllerButtonAction extends Action<ControllerButtonIntent> {
  ControllerButtonAction(this.enabled, this.onPress);
  final bool Function(ZwiftButton) enabled;
  final void Function(ZwiftButton) onPress;

  @override
  bool isEnabled(ControllerButtonIntent intent) => enabled(intent.button);

  @override
  Object invoke(ControllerButtonIntent intent) {
    onPress(intent.button);
    return true; // tells pressControllerButton it was handled
  }
}

/// Where ShifterController sends each new face-button press; tests swap it
/// to count presses.
final controllerButtonProvider =
    Provider<void Function(ZwiftButton)>((ref) => pressControllerButton);

/// A Zwift controller's face buttons have been used this session, so the
/// ride screen shows when they drive the ride.
final controllerInUseProvider = StateProvider<bool>((ref) => false);

/// The ride screen first, while it has focus. Anywhere else the controller
/// is a D-pad: the arrows move focus, A presses, B backs out of a dialog or
/// screen and otherwise goes to the menu. Y and Z do nothing there.
Future<void> pressControllerButton(ZwiftButton b) async {
  // Show where focus is, even after a mouse click or touch hid it.
  FocusManager.instance.highlightStrategy =
      FocusHighlightStrategy.alwaysTraditional;
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return;
  if (Actions.maybeInvoke(context, ControllerButtonIntent(b)) != null) return;
  switch (b) {
    case ZwiftButton.b:
      if (!await Navigator.maybePop(context) && context.mounted) {
        Actions.maybeInvoke(context, const OpenMenuIntent());
      }
    case ZwiftButton.a:
      Actions.maybeInvoke(context, const ActivateIntent());
    case ZwiftButton.up ||
          ZwiftButton.down ||
          ZwiftButton.left ||
          ZwiftButton.right:
      Actions.maybeInvoke(
          context,
          DirectionalFocusIntent(switch (b) {
            ZwiftButton.up => TraversalDirection.up,
            ZwiftButton.down => TraversalDirection.down,
            ZwiftButton.left => TraversalDirection.left,
            _ => TraversalDirection.right,
          }));
    case ZwiftButton.y || ZwiftButton.z:
  }
}
