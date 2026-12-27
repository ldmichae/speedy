import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/prefs.dart';
import '../core/ride_recording.dart';
import '../devices/trainer.dart';
import 'connect_view.dart';
import 'controller_buttons.dart';
import 'ride_commands.dart' show rideFocusProvider;
import 'dashboard_view.dart';
import 'compete_screen.dart';
import 'group_ride_screen.dart';
import 'history_screen.dart';
import 'layout.dart';
import 'navigation.dart';
import 'plan_screen.dart';
import 'preferences_screen.dart';
import 'recorder_controller.dart';
import 'recording_panel.dart';
import 'ride_session.dart';
import 'route_controller.dart';
import 'route_screen.dart';
import 'tour_screen.dart';
import 'trainer_controller.dart';
import 'update_banner.dart';

/// Whether the prank paywall has had its one showing. Remembered.
final prankShownProvider =
    NotifierProvider<PrankShownController, bool>(PrankShownController.new);

class PrankShownController extends PersistedNotifier<bool> {
  static const _key = 'prankShown';

  @override
  bool get defaults => false;

  @override
  bool? read(SharedPreferences p) => p.getBool(_key);

  @override
  Future<void> write(SharedPreferences p, bool v) => p.setBool(_key, v);
}

/// The app's frame: a left dock that leads to every page, and the page.
/// Wide windows get the dock beside the page (icons only, or with labels);
/// narrow ones get it as a drawer behind a small menu bar.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  /// Pages are built the first time they are opened, then kept alive, so the
  /// ride dashboard (and its screen wake lock) survives a look at History.
  final _opened = <AppPage>{AppPage.ride};

  final _scaffold = GlobalKey<ScaffoldState>();
  final _dockFocus = FocusNode(debugLabel: 'dock', skipTraversal: true);

  @override
  void dispose() {
    _dockFocus.dispose();
    super.dispose();
  }

  /// Focus on the current page's entry in the dock, or the drawer opened.
  void _openMenu() {
    final s = _scaffold.currentState;
    // shortcut: the drawer opens but focus may stay on the page behind it;
    // move it in if controllers get used on narrow windows.
    if (s != null && s.hasDrawer) return s.openDrawer();
    // The rail's collapse button comes first, then one entry per page.
    final items = _dockFocus.traversalDescendants.toList();
    if (items.isEmpty) return;
    final i = ref.read(pageProvider).index + 1;
    items[i < items.length ? i : items.length - 1].requestFocus();
  }

  Widget _page(AppPage p) => switch (p) {
        AppPage.ride => const _RidePage(),
        AppPage.devices => const _DevicesPage(),
        AppPage.routes => const RoutesScreen(),
        AppPage.tours => const ToursScreen(),
        AppPage.compete => const CompeteScreen(),
        AppPage.group => const GroupRideScreen(),
        AppPage.plans => const PlansScreen(),
        AppPage.history => const HistoryScreen(),
        AppPage.preferences => const PreferencesScreen(),
      };

  Future<void> _offerStage(int next) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Stage $next done'),
        content: Text('Carry on into stage ${next + 1}?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Stop here')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Continue')),
        ],
      ),
    );
    if (yes == true) {
      ref.read(rideSessionProvider.notifier).continueTour();
    } else if (yes == false && mounted) {
      await endRide(context, ref);
    }
  }

  /// A prank: nothing is for sale, and the ride records behind it.
  Future<void> _prankPaywall() async {
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true,
        title: const Text('Your free pedalling trial has ended'),
        content: const Text(
            'Upgrade to Indoor Cycling Ultra Pro Max to unlock:\n\n'
            '- Both pedals\n'
            '- Downhills\n'
            '- Breathing above 150 W\n'
            '- Sweat (ad-free)\n\n'
            'Only \$4.99 per pedal stroke. Coasting billed separately.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Sell my bike')),
          FilledButton(
              // Focused so a controller can dismiss it too.
              autofocus: true,
              onPressed: () => Navigator.pop(c),
              child: const Text('Take my money')),
        ],
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Just kidding, riding is free. '
            'Your ride is already recording!')));
  }

  @override
  Widget build(BuildContext context) {
    final page = ref.watch(pageProvider);
    // Every way of starting a ride ends up here; resuming a pause does not.
    ref.listen(recorderProvider.select((r) => r.status), (was, now) {
      if (was == RecStatus.idle &&
          now == RecStatus.recording &&
          !ref.read(prankShownProvider)) {
        ref.read(prankShownProvider.notifier).put(true);
        _prankPaywall();
      }
    });
    ref.listen(nextStageProvider, (_, next) {
      if (next != null) _offerStage(next);
    });
    // Back on the ride page (from the dock, or a ride started elsewhere),
    // the ride screen takes focus again for the keys and controller buttons.
    ref.listen(pageProvider, (_, p) {
      if (p == AppPage.ride) {
        WidgetsBinding.instance.addPostFrameCallback(
            (_) => ref.read(rideFocusProvider).requestFocus());
      }
    });
    _opened.add(page);
    final body = IndexedStack(
      index: page.index,
      children: [
        for (final p in AppPage.values)
          _opened.contains(p) ? _page(p) : const SizedBox.shrink(),
      ],
    );

    final content = Column(children: [
      const UpdateBanner(),
      const GroupBanner(),
      Expanded(child: body),
    ]);

    final frame = LayoutBuilder(builder: (context, box) {
      if (box.maxWidth >= dockMinWidth) {
        return Scaffold(
          key: _scaffold,
          body: SafeArea(
            child: Row(children: [
              Focus(focusNode: _dockFocus, child: const _Dock()),
              const VerticalDivider(width: 1),
              Expanded(child: content),
            ]),
          ),
        );
      }
      return Scaffold(
        key: _scaffold,
        appBar: AppBar(
          toolbarHeight: 48,
          title: Text(page.label),
        ),
        drawer: const _DockDrawer(),
        body: SafeArea(child: content),
      );
    });
    return Actions(
      actions: {
        OpenMenuIntent: CallbackAction<OpenMenuIntent>(
            onInvoke: (_) => _openMenu()),
      },
      child: frame,
    );
  }
}

/// The ride page: connect to a trainer, then the dashboard.
class _RidePage extends ConsumerWidget {
  const _RidePage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connected = ref.watch(trainerControllerProvider
        .select((s) => s.status == TrainerStatus.connected));
    return Center(
      child: ConstrainedBox(
        constraints:
            BoxConstraints(maxWidth: connected ? wideContentMaxWidth : 720),
        child: connected ? const DashboardView() : const ConnectView(),
      ),
    );
  }
}

/// Pairing at any time: the trainer, heart rate strap and Zwift shifters,
/// whether or not a ride is on.
class _DevicesPage extends StatelessWidget {
  const _DevicesPage();

  @override
  Widget build(BuildContext context) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: const ConnectView(),
        ),
      );
}

/// The left dock beside the page: a slim icon rail, or icons with labels.
class _Dock extends ConsumerWidget {
  const _Dock();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final expanded = ref.watch(dockExpandedProvider);
    final page = ref.watch(pageProvider);
    final theme = Theme.of(context);
    final toggle = IconButton(
      tooltip: expanded ? 'Collapse menu' : 'Expand menu',
      icon: Icon(expanded ? Icons.chevron_left : Icons.chevron_right),
      onPressed: ref.read(dockExpandedProvider.notifier).toggle,
    );

    return NavigationRail(
      extended: expanded,
      minWidth: dockCollapsedWidth,
      minExtendedWidth: dockExpandedWidth,
      labelType: NavigationRailLabelType.none,
      selectedIndex: page.index,
      onDestinationSelected: (i) {
        ref.read(pageProvider.notifier).state = AppPage.values[i];
        // Already on the ride page, so HomeScreen's listener won't fire.
        if (AppPage.values[i] == AppPage.ride) {
          ref.read(rideFocusProvider).requestFocus();
        }
      },
      leading: Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 8),
        child: expanded
            ? SizedBox(
                width: dockExpandedWidth,
                child: Row(children: [
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text('Indoor Cycling',
                        style: theme.textTheme.titleMedium,
                        overflow: TextOverflow.ellipsis),
                  ),
                  toggle,
                ]),
              )
            : toggle,
      ),
      destinations: [
        for (final p in AppPage.values)
          NavigationRailDestination(
            icon: Tooltip(message: p.label, child: Icon(p.icon)),
            selectedIcon: Tooltip(message: p.label, child: Icon(p.selectedIcon)),
            label: Text(p.label),
          ),
      ],
    );
  }
}

/// The dock as a drawer, for narrow windows.
class _DockDrawer extends ConsumerWidget {
  const _DockDrawer();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(pageProvider);
    return NavigationDrawer(
      selectedIndex: page.index,
      onDestinationSelected: (i) {
        ref.read(pageProvider.notifier).state = AppPage.values[i];
        Navigator.of(context).pop(); // close the drawer
      },
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 16, 16, 12),
          child: Text('Indoor Cycling',
              style: Theme.of(context).textTheme.titleMedium),
        ),
        for (final p in AppPage.values)
          NavigationDrawerDestination(
            icon: Icon(p.icon),
            selectedIcon: Icon(p.selectedIcon),
            label: Text(p.label),
          ),
      ],
    );
  }
}
