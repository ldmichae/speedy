import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/dashboard_layout.dart';
import '../core/ride_recording.dart';
import 'dashboard_grid.dart';
import 'dashboard_layout_controller.dart';
import 'focus_views.dart';
import 'layout.dart';
import 'ride_view_controller.dart';
import 'plan_screen.dart';
import 'recorder_controller.dart';
import 'recording_panel.dart';
import 'trainer_controller.dart';
import 'ride_commands.dart';
import 'controller_buttons.dart';
import '../devices/zwift/zwift_controller.dart' show ZwiftButton;
import 'connect_view.dart' show disconnectTrainer;
import 'world_view.dart';

class DashboardView extends ConsumerStatefulWidget {
  const DashboardView({super.key});

  @override
  ConsumerState<DashboardView> createState() => _DashboardViewState();
}

/// Narrower than this, the view switch sits above the record bar.
const _oneRowMinWidth = 640.0;

class _DashboardViewState extends ConsumerState<DashboardView> {
  bool _editing = false;

  /// Holds focus for the keyboard shortcuts and controller buttons, and gets
  /// it back after every click, so Space never re-presses whichever button
  /// was clicked last.
  late final FocusNode _focus = ref.read(rideFocusProvider);

  /// The ride screen itself has focus (not a button, the menu or a dialog).
  bool _rideFocused = false;

  void _onFocus() {
    if (_focus.hasPrimaryFocus != _rideFocused) {
      setState(() => _rideFocused = _focus.hasPrimaryFocus);
    }
  }

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
    // Keep the screen (and browser tab) awake during a ride.
    WakelockPlus.enable().catchError((_) {});
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocus);
    WakelockPlus.disable().catchError((_) {});
    super.dispose();
  }


  /// The ride views, always visible: it is the main mode switch. Icons only,
  /// named by tooltip, to stay narrow (segments are all as wide as the
  /// widest, so even one label would widen every one). [height] matches the
  /// record bar when they share a row.
  Widget _viewSwitch(RideView view, {double? height}) =>
      SegmentedButton<RideView>(
        showSelectedIcon: false,
        style: ButtonStyle(
          visualDensity: isTouchUi(context) ? null : VisualDensity.compact,
          minimumSize:
              height == null ? null : WidgetStatePropertyAll(Size(0, height)),
        ),
        segments: [
          for (final v in RideView.values)
            ButtonSegment(
                value: v,
                tooltip: v.label,
                icon: Icon(switch (v) {
                  RideView.dashboard => Icons.dashboard_outlined,
                  RideView.map => Icons.map_outlined,
                  RideView.chart => Icons.show_chart,
                  RideView.world => Icons.landscape_outlined,
                })),
        ],
        selected: {view},
        onSelectionChanged: (s) {
          setState(() => _editing = false); // only the dashboard is editable
          ref.read(rideViewProvider.notifier).set(s.first);
        },
      );

  /// The trainer, Edit layout (dashboard only) and Disconnect, behind one
  /// button on the record bar.
  Widget _viewMenu(String? deviceName, RideView view) => PopupMenuButton<Object>(
        tooltip: 'View and trainer',
        // Narrower than the default 48 px on desktop, to fit the record bar.
        style: isTouchUi(context)
            ? null
            : IconButton.styleFrom(
                minimumSize: const Size(36, 36), padding: EdgeInsets.zero),
        icon: const Icon(Icons.more_vert),
        onSelected: (v) {
          if (v == 'edit') {
            setState(() => _editing = true);
          } else {
            disconnectTrainer(context, ref);
          }
        },
        itemBuilder: (context) => [
          PopupMenuItem(
              enabled: false,
              child: Row(children: [
                const Icon(Icons.bluetooth_connected, size: 18),
                const SizedBox(width: 8),
                Flexible(child: Text(deviceName ?? 'Trainer')),
              ])),
          const PopupMenuDivider(),
          if (view == RideView.dashboard && !_editing)
            const PopupMenuItem(
                value: 'edit',
                child: Row(children: [
                  Icon(Icons.dashboard_customize_outlined, size: 18),
                  SizedBox(width: 8),
                  Text('Edit layout'),
                ])),
          const PopupMenuDivider(),
          PopupMenuItem(
              value: 'disconnect',
              child: Text('Disconnect',
                  style: TextStyle(color: Theme.of(context).colorScheme.error))),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final deviceName = ref.watch(trainerControllerProvider.select((s) => s.deviceName));
    final error = ref.watch(trainerControllerProvider.select((s) => s.error));
    final theme = Theme.of(context);
    final view = ref.watch(rideViewProvider);
    // Not recording, the controller is a D-pad starting on Record or Resume,
    // so it can reach Stop; recording, it drives the ride. Not while a dialog
    // (Stop's own) or another page is in front.
    ref.listen(recorderProvider.select((r) => r.status), (_, s) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            !ref.read(rideCommandsProvider).onRidePage ||
            !(ModalRoute.of(context)?.isCurrent ?? true)) {
          return;
        }
        s == RecStatus.recording
            ? _focus.requestFocus()
            : ref.read(recordButtonFocusProvider).requestFocus();
      });
    });
    final status = ref.watch(recorderProvider.select((r) => r.status));
    final active = status != RecStatus.idle;
    // The controller's face buttons drive the ride (see _controllerButton),
    // rather than moving focus: worth seeing from the bike.
    final driving = ref.watch(controllerInUseProvider) &&
        status == RecStatus.recording &&
        _rideFocused &&
        !_editing;

    // Controls and tiles read as one workout: outlined together while a
    // ride is being recorded; thicker, recoloured and labelled while the
    // controller drives it.
    Widget outlined(Widget child) {
      final ring = driving
          ? theme.colorScheme.tertiary
          : active
              ? theme.colorScheme.primary
              : Colors.transparent;
      final box = Container(
        padding: EdgeInsets.all(active ? 12 : 0),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: ring, width: driving ? 3 : 1.5),
        ),
        child: child,
      );
      // Always this Stack, the label only coming and going: swapping the
      // wrapper would rebuild the ride content (maps, the World scene).
      return Stack(
          clipBehavior: Clip.none, fit: StackFit.passthrough, children: [
        box,
        // On the ring's top edge, like a legend.
        if (driving) Positioned(
          top: -12,
          right: 24,
          child: DecoratedBox(
            key: const Key('rideControls'),
            decoration: BoxDecoration(
                color: ring, borderRadius: BorderRadius.circular(999)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.sports_esports,
                    size: 16, color: theme.colorScheme.onTertiary),
                const SizedBox(width: 6),
                Text('Ride controls',
                    style: theme.textTheme.labelMedium
                        ?.copyWith(color: theme.colorScheme.onTertiary)),
              ]),
            ),
          ),
        ),
      ]);
    }
    // At the top, where a mid-ride fault is seen, not below the tiles.
    final errorBanner = error == null
        ? null
        : Card(
            margin: const EdgeInsets.only(bottom: 12),
            color: theme.colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(children: [
                Icon(Icons.error_outline,
                    color: theme.colorScheme.onErrorContainer),
                const SizedBox(width: 12),
                Expanded(
                    child: Text(error,
                        style: TextStyle(
                            color: theme.colorScheme.onErrorContainer))),
              ]),
            ),
          );

    return LayoutBuilder(builder: (context, box) {
      final compact = !isWideLayout(box.maxWidth);
      final bar = WorkoutBar(trailing: _viewMenu(deviceName, view));
      // With room, the views and the record bar share one row, saving a
      // row's height; narrow windows keep them stacked.
      final header = [
        if (errorBanner != null) errorBanner,
        if (box.maxWidth >= _oneRowMinWidth) ...[
          const PlanBar(),
          Row(children: [
            _viewSwitch(view, height: isTouchUi(context) ? 64 : 48),
            const SizedBox(width: 12),
            Expanded(child: bar),
          ]),
        ] else ...[
          _viewSwitch(view),
          const SizedBox(height: 12),
          const PlanBar(),
          bar,
        ],
        const SizedBox(height: 12),
      ];

      final Widget content;
      if (view == RideView.dashboard && !_editing && box.maxHeight >= 480) {
        // The header stays put and the tiles fill the rest of the window,
        // scrolling only when even 100 px rows don't fit. Too short a
        // window (a phone on its side) scrolls the whole page instead.
        content = Padding(
          padding: const EdgeInsets.all(16),
          child: outlined(Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ...header,
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, area) => SingleChildScrollView(
                      child: DashboardGrid(
                          editing: false,
                          compact: compact,
                          fillHeight: area.maxHeight),
                    ),
                  ),
                ),
              ])),
        );
      } else if (view == RideView.dashboard) {
        content = ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_editing) ...[
              _EditToolbar(onDone: () => setState(() => _editing = false)),
              const SizedBox(height: 12),
            ],
            outlined(Column(
                crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ...header,
              DashboardGrid(editing: _editing, compact: compact),
            ])),
          ],
        );
      } else {
        // Map or chart over fixed metrics, sized to the window so the page
        // does not scroll. Below a minimum height it scrolls rather than
        // squashing the map. The world has its metrics on its own HUD.
        final strip = view != RideView.world;
        final minHeight = 400 + (strip ? MetricStrip.heightFor(compact) : 0.0);
        content = SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            height: math.max(box.maxHeight - 32, minHeight),
            child: Column(children: [
              Expanded(
                child: outlined(Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ...header,
                      Expanded(
                          child: switch (view) {
                              RideView.world => const WorldFocus(),
                              RideView.chart => const ChartFocus(),
                              _ => const MapFocus(),
                          }),
                      if (strip) ...[
                        const SizedBox(height: 12),
                        MetricStrip(compact: compact),
                      ],
                    ])),
              ),
            ]),
          ),
        );
      }

      // Keyboard: Space records, pauses or resumes; the arrow keys move the
      // ERG target by 5 W (25 W with Shift), or shift gears on a simulated
      // route. Off while arranging tiles.
      final commands = ref.read(rideCommandsProvider);
      bool onTop() => ModalRoute.of(context)?.isCurrent ?? true;
      return Actions(
        actions: {
          // Not B: that goes to the menu (see pressControllerButton).
          // Only while the ride screen as a whole has focus (as the ring
          // shows): recording, they drive the ride; not recording, a press
          // puts focus on Record or Resume (A presses it). On a button they
          // are a D-pad.
          ControllerButtonIntent: ControllerButtonAction(
              (b) =>
                  b != ZwiftButton.b &&
                  _focus.hasPrimaryFocus &&
                  !_editing &&
                  onTop() &&
                  commands.onRidePage,
              _controllerButton),
        },
        child: CallbackShortcuts(
          bindings: _editing ? const {} : rideShortcuts(commands, onTop),
          child: Focus(
            focusNode: _focus,
            autofocus: true,
            child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerUp: (_) =>
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _focus.requestFocus();
              }),
              child: content,
            ),
          ),
        ),
      );
    });
  }

  /// Arrows: views left and right, ERG step up and down. A records or
  /// pauses, Z switches ERG and the road, Y Just ride.
  void _controllerButton(ZwiftButton b) {
    final c = ref.read(rideCommandsProvider);
    if (ref.read(recorderProvider).status != RecStatus.recording) {
      return b == ZwiftButton.a
          ? c.toggleRecording()
          : ref.read(recordButtonFocusProvider).requestFocus();
    }
    void say(String m) => ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
          SnackBar(content: Text(m), duration: const Duration(seconds: 2)));
    switch (b) {
      case ZwiftButton.left || ZwiftButton.right:
        setState(() => _editing = false); // as the view switch does
        c.cycleView(b == ZwiftButton.right ? 1 : -1);
      case ZwiftButton.up || ZwiftButton.down:
        say('ERG step ${c.stepErg(b == ZwiftButton.up ? 1 : -1)} W');
      case ZwiftButton.a:
        c.toggleRecording();
      case ZwiftButton.z:
        if (!c.toggleRoad()) {
          say("Can't switch now: a plan or race sets the trainer, or the "
              'route has no heights.');
        }
      case ZwiftButton.y:
        if (!c.toggleJustRide()) say('Just ride is part of the World view.');
      case ZwiftButton.b:
    }
  }
}

class _EditToolbar extends ConsumerWidget {
  const _EditToolbar({required this.onDone});

  final VoidCallback onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layout = ref.watch(dashboardLayoutProvider);
    final c = ref.read(dashboardLayoutProvider.notifier);
    final unplaced = layout.unplaced;
    final isStandard = layout.toJson() == DashboardLayout.standard.toJson();

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text('Drag tiles to rearrange. The gear resizes a tile or '
                'changes what it shows.'),
            PopupMenuButton<TileKind>(
              enabled: unplaced.isNotEmpty,
              tooltip: unplaced.isEmpty ? 'Everything is already on the dashboard' : 'Add tile',
              onSelected: c.add,
              itemBuilder: (_) => [
                for (final k in unplaced) PopupMenuItem(value: k, child: Text(k.label)),
              ],
              child: Chip(
                avatar: const Icon(Icons.add, size: 18),
                label: const Text('Add tile'),
                side: unplaced.isEmpty ? BorderSide.none : null,
              ),
            ),
            TextButton(
              onPressed: isStandard ? null : c.reset,
              child: const Text('Reset to default'),
            ),
            FilledButton(onPressed: onDone, child: const Text('Done')),
          ],
        ),
      ),
    );
  }
}
