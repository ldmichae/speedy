import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/group_ride.dart';
import '../core/route.dart';
import '../core/units.dart';
import 'compete_controller.dart';
import 'course_riders.dart';
import 'group_ride_controller.dart';
import 'navigation.dart';
import 'ride_session.dart';
import 'route_controller.dart';
import 'trainer_controller.dart';
import 'units_controller.dart';

/// How far [meters] is from you at [me], e.g. "120 m ahead".
String groupGapText(double meters, double me, UnitSystem units) =>
    '${routeDistanceText((meters - me).abs(), units)} '
    '${meters >= me ? 'ahead' : 'behind'}';

/// The Group ride tab: start a group (a route and how many riders) or join
/// one by its code; then the lobby until everyone is in, the count-in, and
/// who is where once riding.
class GroupRideScreen extends ConsumerWidget {
  const GroupRideScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = ref.watch(groupRideProvider);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ref.watch(groupRideUrlProvider) == null
                ? const Text('Group rides are not available in this build.')
                : g == null
                    ? const _Setup()
                    : _Group(g),
          ),
        ),
      ],
    );
  }
}

class _Setup extends ConsumerStatefulWidget {
  const _Setup();

  @override
  ConsumerState<_Setup> createState() => _SetupState();
}

class _SetupState extends ConsumerState<_Setup> {
  late final _name = TextEditingController(
      text: ref.read(groupRideProvider.notifier).savedName);
  final _code = TextEditingController();
  String? _codeError;
  SavedRoute? _route;
  int _size = 2;

  @override
  void dispose() {
    _name.dispose();
    _code.dispose();
    super.dispose();
  }

  void _join() {
    final code = parseGroupCode(_code.text);
    setState(() => _codeError =
        code == null ? 'Codes are 6 letters or numbers' : null);
    if (code != null) {
      ref.read(groupRideProvider.notifier).join(code, _name.text);
    }
  }

  @override
  Widget build(BuildContext context) {
    final routes = ref.watch(routesProvider);
    // The route you are riding, if it is a saved one; else the first.
    final riding = ref.watch(routeProgressProvider.select((p) => p?.course));
    final route = routes.contains(_route)
        ? _route
        : routes.contains(riding)
            ? riding as SavedRoute
            : routes.firstOrNull;
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Ride a route with friends: everyone waits in the group '
            'until all are in, starts together, and sees the others on the '
            'road and the map.'),
        const SizedBox(height: 16),
        TextField(
          controller: _name,
          maxLength: 24,
          decoration: const InputDecoration(labelText: 'Your name'),
        ),
        const SizedBox(height: 8),
        Text('Start a group', style: text.titleMedium),
        const SizedBox(height: 8),
        if (route == null)
          Row(children: [
            const Expanded(child: Text('Save a route first to ride it as a group.')),
            TextButton(
              onPressed: () =>
                  ref.read(pageProvider.notifier).state = AppPage.routes,
              child: const Text('Routes'),
            ),
          ])
        else ...[
          DropdownButtonFormField<SavedRoute>(
            key: ValueKey(route), // shows the default once routes load
            initialValue: route,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Route'),
            items: [
              for (final r in routes)
                DropdownMenuItem(
                    value: r,
                    child: Text(
                        '${r.name} · ${routeDistanceText(r.lengthMeters, ref.watch(rideUnitsProvider))}',
                        overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (r) => setState(() => _route = r),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            key: const Key('groupSize'),
            initialValue: _size,
            decoration: const InputDecoration(labelText: 'Riders, you included'),
            items: [
              for (var n = groupSizes.min; n <= groupSizes.max; n++)
                DropdownMenuItem(value: n, child: Text('$n')),
            ],
            onChanged: (n) => setState(() => _size = n ?? _size),
          ),
          const SizedBox(height: 12),
          FilledButton(
            key: const Key('startGroup'),
            onPressed: () => ref
                .read(groupRideProvider.notifier)
                .host(newGroupCode(), route, _size, _name.text),
            child: const Text('Create group'),
          ),
        ],
        const SizedBox(height: 24),
        Text('Join a group', style: text.titleMedium),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: TextField(
              key: const Key('groupCode'),
              controller: _code,
              textCapitalization: TextCapitalization.characters,
              decoration:
                  InputDecoration(labelText: 'Group code', errorText: _codeError),
              onSubmitted: (_) => _join(),
            ),
          ),
          const SizedBox(width: 8),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: OutlinedButton(onPressed: _join, child: const Text('Join')),
          ),
        ]),
      ],
    );
  }
}

/// The group you are in: the code to share, the lobby or the count-in, and
/// every rider.
class _Group extends ConsumerWidget {
  const _Group(this.g);
  final GroupRide g;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ctrl = ref.read(groupRideProvider.notifier);
    final here = ref.watch(groupRidersHereProvider);
    final me = ref.watch(routeProgressProvider)?.meters;
    final units = ref.watch(rideUnitsProvider);
    final text = Theme.of(context).textTheme;
    final route = g.route;

    String where(GroupRider r) {
      if (!g.started) return 'Here';
      if (!here.containsValue(r) || me == null) return 'Not on the route';
      return [
        groupGapText(r.meters, me, units),
        if (r.watts != null) '${r.watts} W',
      ].join(' · ');
    }

    final status = g.error ??
        (!g.connected
            ? 'Connecting…'
            : route == null
                ? 'Getting the route…'
                : g.started
                    ? 'Riding ${route.name}.'
                    : g.countdown != null
                        ? 'Starting…'
                        : g.full
                            ? (g.host
                                ? 'Everyone is in.'
                                : 'Everyone is in. Waiting for the host to start.')
                            : 'Waiting for riders: ${g.here} of ${g.max} in. '
                                'Share the code.');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          Text('Group ', style: text.headlineSmall),
          SelectableText(g.code,
              style: text.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
          IconButton(
            tooltip: 'Copy code',
            icon: const Icon(Icons.copy),
            onPressed: () => Clipboard.setData(ClipboardData(text: g.code)),
          ),
        ]),
        if (route != null)
          Text('${route.name} · ${routeDistanceText(route.lengthMeters, units)}'
              ' · ${g.max} riders'),
        const SizedBox(height: 8),
        Semantics(liveRegion: true, child: Text(status)),
        if (g.countdown case final n?)
          Center(
            child: Semantics(
              liveRegion: true,
              label: 'Starting in $n',
              child: Text('$n',
                  style: text.displayLarge
                      ?.copyWith(fontWeight: FontWeight.bold)),
            ),
          ),
        const SizedBox(height: 8),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.person),
          title: Text(g.host ? 'You (host)' : 'You'),
        ),
        for (final r in g.riders.values)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.directions_bike),
            title: Text(r.name),
            subtitle: Text(where(r)),
          ),
        const SizedBox(height: 16),
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (g.host && g.waiting)
            FilledButton.icon(
              key: const Key('startGroupRide'),
              icon: const Icon(Icons.flag),
              label: Text(g.full
                  ? 'Start ride (${GroupRideController.countdownSeconds} s count-in)'
                  : 'Start without everyone (${g.here} of ${g.max})'),
              onPressed: ctrl.start,
            ),
          if (g.error != null)
            FilledButton.tonal(
                onPressed: ctrl.rejoin, child: const Text('Join again')),
          OutlinedButton(onPressed: ctrl.leave, child: const Text('Leave group')),
        ]),
      ],
    );
  }
}

/// Over the ride views while riding with a group: you and everyone on your
/// route, front first, with their power and how far ahead or behind you
/// they are. Nothing when no one else is on your route.
class GroupStandings extends ConsumerWidget {
  const GroupStandings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final here = ref.watch(groupRidersHereProvider);
    final me = ref.watch(routeProgressProvider)?.meters;
    if (here.isEmpty || me == null) return const SizedBox.shrink();
    final units = ref.watch(rideUnitsProvider);
    // Colours as on the map and in the World view (ghosts take the first).
    final ghosts =
        ref.watch(competeProvider.select((r) => r?.rivals.length ?? 0));
    final watts = ref.watch(
        trainerControllerProvider.select((s) => s.smoothedPower?.round()));
    final rows = [
      (you: true, name: 'You', color: const Color(0xFF2563EB), meters: me, watts: watts),
      for (final r in here.values)
        (
          you: false,
          name: r.name,
          color: riderColor(ghosts + r.slot),
          meters: r.meters,
          watts: r.watts,
        ),
    ]..sort((a, b) => b.meters.compareTo(a.meters));
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    return DecoratedBox(
      key: const Key('groupStandings'),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: IntrinsicWidth(
          child: Column(children: [
            for (final (i, r) in rows.indexed)
              Row(children: [
                SizedBox(width: 18, child: Text('${i + 1}', style: small)),
                Icon(Icons.circle, size: 10, color: r.color),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(r.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: r.you
                                ? const TextStyle(fontWeight: FontWeight.bold)
                                : null),
                        Text(
                            [
                              if (!r.you) groupGapText(r.meters, me, units),
                              if (r.watts != null) '${r.watts} W',
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: small),
                      ]),
                ),
              ]),
          ]),
        ),
      ),
    );
  }
}

/// World view button: opens the Group ride tab; shows how many others are
/// with you.
class GroupRideButton extends ConsumerWidget {
  const GroupRideButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(groupRideUrlProvider) == null) return const SizedBox.shrink();
    final g = ref.watch(groupRideProvider);
    final count = g?.riders.length ?? 0;
    return IconButton(
      key: const Key('groupRide'),
      tooltip: g == null ? 'Group ride' : 'Group ${g.code}',
      isSelected: g?.connected ?? false,
      onPressed: () => ref.read(pageProvider.notifier).state = AppPage.group,
      style: IconButton.styleFrom(
        backgroundColor:
            Theme.of(context).colorScheme.surface.withValues(alpha: 0.9),
      ),
      icon: Badge(
        isLabelVisible: count > 0,
        label: Text('$count'),
        child: Icon(g?.error != null ? Icons.group_off : Icons.group),
      ),
    );
  }
}

/// Across the top of every tab while your group waits or counts in, so you
/// can warm up anywhere and still see the start coming.
class GroupBanner extends ConsumerWidget {
  const GroupBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = ref.watch(groupRideProvider);
    if (g == null || g.started || !g.connected) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final n = g.countdown;
    return Material(
      color: scheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Row(children: [
          const Icon(Icons.group, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(n != null
                  ? 'Group ${g.code}: starting in $n'
                  : 'Group ${g.code}: ${g.here} of ${g.max ?? '?'} riders in'),
            ),
          ),
          if (ref.watch(pageProvider) != AppPage.group)
            TextButton(
              onPressed: () =>
                  ref.read(pageProvider.notifier).state = AppPage.group,
              child: const Text('Open'),
            ),
        ]),
      ),
    );
  }
}
