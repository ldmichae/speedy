import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/loopback_sign_in.dart';
import '../core/ride_export.dart';
import '../core/ride_record.dart';
import '../core/route.dart';
import '../core/strava.dart';
import 'format.dart';
import 'secrets.dart';

/// The Strava client, or null when this build has no Strava settings (then
/// nothing about Strava is shown). Replaced in tests.
final stravaProvider = Provider<Strava?>((ref) {
  final c = StravaConfig.fromEnvironment;
  return c == null ? null : Strava(c);
});

/// Opens the sign-in page and waits for its redirect; replaced in tests.
/// Strava only accepts redirects to the app's callback domain, and always
/// allows localhost.
final stravaBrowserProvider =
    Provider<Future<Map<String, String>> Function(Uri Function(Uri) url)>(
        (ref) => (url) => loopbackSignIn(url, service: 'Strava', host: 'localhost'));

final stravaSessionProvider =
    AsyncNotifierProvider<StravaSessionController, StravaSession?>(StravaSessionController.new);

/// The connected Strava account, if any, kept in the keychain.
class StravaSessionController extends AsyncNotifier<StravaSession?> {
  static const _key = 'stravaSession';
  Future<StravaSession>? _refreshing;

  Strava get _strava => ref.read(stravaProvider) ?? (throw const StravaError('Strava is not set up in this build.'));

  @override
  Future<StravaSession?> build() async {
    final raw = await readSecret(ref, _key);
    if (raw == null) return null;
    try {
      return StravaSession.fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  /// Opens Strava's sign-in in the browser. True if the connection could be
  /// saved; false if it lasts only until the app closes. Throws
  /// [StravaError] (or StateError from the browser step) on failure.
  Future<bool> signIn() async => _save(await _strava.signIn(ref.read(stravaBrowserProvider)));

  /// Revokes and forgets the connection. False if Strava did not confirm
  /// the revocation (the app forgets it anyway).
  Future<bool> signOut() async {
    final s = state.value;
    state = const AsyncData(null);
    await writeSecret(ref, _key, null);
    return s == null || await _strava.deauthorize(s);
  }

  /// A current access token, refreshed when within five minutes of expiry,
  /// one refresh at a time.
  Future<String> accessToken() async {
    final s = state.value ?? await future;
    if (s == null) throw const StravaError('Connect Strava in Preferences first.', signInAgain: true);
    if (s.expiresAt.isAfter(DateTime.now().add(const Duration(minutes: 5)))) return s.accessToken;
    final pending = _refreshing ??= () async {
      try {
        final fresh = await _strava.refresh(s);
        await _save(fresh);
        return fresh;
      } on StravaError catch (e) {
        if (e.signInAgain) {
          state = const AsyncData(null);
          await writeSecret(ref, _key, null);
        }
        rethrow;
      } finally {
        _refreshing = null;
      }
    }();
    return (await pending).accessToken;
  }

  /// Runs [call] with a current token; a 401 there means the connection
  /// was revoked on Strava's side, so it is forgotten.
  Future<T> _withToken<T>(Future<T> Function(String token) call) async {
    try {
      return await call(await accessToken());
    } on StravaError catch (e) {
      if (e.signInAgain) {
        state = const AsyncData(null);
        await writeSecret(ref, _key, null);
      }
      rethrow;
    }
  }

  /// Uploads [ride] as a FIT file; returns the Strava activity id.
  Future<int> upload(RideRecord ride) => _withToken((t) => _strava.uploadFit(
        t,
        RideFormat.fit.encode(ride.samples, ride.startedAt),
        name: rideTitle(ride.startedAt),
        externalId: 'indoor-cycling-${ride.id}',
      ));

  Future<List<StravaRoute>> routes() async {
    final s = state.value ?? await future;
    if (s == null) throw const StravaError('Connect Strava in Preferences first.', signInAgain: true);
    return _withToken((t) => _strava.routes(t, s.athleteId));
  }

  Future<SavedRoute> route(StravaRoute r) => _withToken((t) => _strava.route(t, r));

  Future<bool> _save(StravaSession s) async {
    state = AsyncData(s);
    return writeSecret(ref, _key, jsonEncode(s.toJson()));
  }
}
