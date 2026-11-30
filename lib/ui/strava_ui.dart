import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/ride_record.dart';
import '../core/route.dart';
import '../core/strava.dart';
import 'strava_controller.dart';
import 'units_controller.dart';
import '../core/units.dart';

String _message(Object e) => '$e'.replaceFirst('Bad state: ', '');

/// Connect or disconnect Strava, in Preferences.
class StravaConnect extends ConsumerStatefulWidget {
  const StravaConnect({super.key});

  @override
  ConsumerState<StravaConnect> createState() => _StravaConnectState();
}

class _StravaConnectState extends ConsumerState<StravaConnect> {
  bool _busy = false;
  String? _note;

  Future<void> _run(Future<String?> Function() action) async {
    setState(() {
      _busy = true;
      _note = null;
    });
    String? note;
    try {
      note = await action();
    } catch (e) {
      note = _message(e);
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _note = note;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stravaSessionProvider).value;
    final c = ref.read(stravaSessionProvider.notifier);
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (s == null)
        FilledButton.icon(
          onPressed: _busy
              ? null
              : () => _run(() async => await c.signIn()
                  ? null
                  : 'Could not save to the system keychain; you stay connected until the app closes.'),
          icon: const Icon(Icons.link),
          label: const Text('Connect Strava'),
        )
      else ...[
        Text('Connected${s.athleteName == null ? '' : ' as ${s.athleteName}'}.'),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: _busy
              ? null
              : () => _run(() async => await c.signOut()
                  ? null
                  : 'Disconnected here, but Strava did not confirm it. You can also '
                      'revoke access in Strava settings under My Apps.'),
          child: const Text('Disconnect'),
        ),
      ],
      if (_busy && s == null) ...[
        const SizedBox(height: 8),
        Text('Finish connecting in your browser…', style: theme.textTheme.bodySmall),
      ],
      if (_note != null) ...[
        const SizedBox(height: 8),
        Text(_note!, style: TextStyle(color: theme.colorScheme.error)),
      ],
    ]);
  }
}

/// Uploads [ride] to Strava and says how it went in a snackbar.
Future<void> uploadRideToStrava(BuildContext context, WidgetRef ref, RideRecord ride) async {
  final messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(const SnackBar(content: Text('Uploading to Strava…')));
  String text;
  try {
    await ref.read(stravaSessionProvider.notifier).upload(ride);
    text = 'Uploaded to Strava.';
  } catch (e) {
    text = _message(e);
  }
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

/// Lists the rider's Strava routes and downloads the one picked; null if
/// cancelled. Problems are shown in a snackbar.
Future<SavedRoute?> pickStravaRoute(BuildContext context, WidgetRef ref) async {
  final messenger = ScaffoldMessenger.of(context);
  final c = ref.read(stravaSessionProvider.notifier);
  try {
    final routes = await c.routes();
    if (!context.mounted) return null;
    if (routes.isEmpty) {
      messenger.showSnackBar(const SnackBar(content: Text('No routes saved on Strava yet.')));
      return null;
    }
    final units = ref.read(rideUnitsProvider);
    final picked = await showDialog<StravaRoute>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Import from Strava'),
        children: [
          SizedBox(
            width: 420,
            height: 400,
            child: ListView(children: [
              for (final r in routes)
                ListTile(
                  title: Text(r.name),
                  subtitle: Text('${distanceIn(r.distanceMeters / 1000, units).toStringAsFixed(1)} '
                      '${distanceUnit(units)}'),
                  onTap: () => Navigator.pop(ctx, r),
                ),
            ]),
          ),
        ],
      ),
    );
    if (picked == null) return null;
    return await c.route(picked);
  } on FormatException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(_message(e))));
  }
  return null;
}
