import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'gpx.dart';
import 'route.dart';

const _authorize = 'https://www.strava.com/oauth/authorize';
const _deauthorize = 'https://www.strava.com/oauth/deauthorize';
const _api = 'https://www.strava.com/api/v3';

/// Uploading rides needs activity:write; private routes need read_all.
const _scopes = ['read', 'read_all', 'activity:write'];

/// Build-time settings, from `--dart-define`s (see README). Neither is a
/// secret: the client secret stays on the token server.
class StravaConfig {
  const StravaConfig(this.clientId, this.tokenUrl);
  final String clientId;

  /// The token server (worker/strava-token) that holds the client secret.
  final Uri tokenUrl;

  /// Null when the build was not given both, so Strava is hidden.
  static StravaConfig? get fromEnvironment {
    const id = String.fromEnvironment('STRAVA_CLIENT_ID');
    const url = String.fromEnvironment('STRAVA_TOKEN_URL');
    final u = Uri.tryParse(url);
    if (id.isEmpty || u == null || !u.hasScheme) return null;
    return StravaConfig(id, u);
  }
}

/// A connected Strava account. [toJson] holds secrets: keychain only.
class StravaSession {
  const StravaSession({
    required this.athleteId,
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
    this.athleteName,
  });

  final int athleteId;
  final String? athleteName;
  final String accessToken;
  final String refreshToken;
  final DateTime expiresAt;

  Map<String, Object?> toJson() => {
        'athlete_id': athleteId,
        'athlete_name': athleteName,
        'access_token': accessToken,
        'refresh_token': refreshToken,
        'expires_at': expiresAt.toIso8601String(),
      };

  /// Null if [j] is not a usable session (stored data is never trusted).
  static StravaSession? fromJson(Object? j) {
    if (j is! Map) return null;
    final expires = DateTime.tryParse('${j['expires_at']}');
    final id = j['athlete_id'];
    if (expires == null || id is! int || j['access_token'] is! String || j['refresh_token'] is! String) {
      return null;
    }
    return StravaSession(
      athleteId: id,
      athleteName: j['athlete_name'] as String?,
      accessToken: j['access_token'] as String,
      refreshToken: j['refresh_token'] as String,
      expiresAt: expires,
    );
  }
}

/// Strava trouble to show the rider.
class StravaError implements Exception {
  const StravaError(this.message, {this.signInAgain = false});
  final String message;

  /// The saved connection is dead; the rider must connect again.
  final bool signInAgain;
  @override
  String toString() => message;
}

/// A route saved on Strava, as listed (not yet downloaded).
class StravaRoute {
  const StravaRoute(this.id, this.name, this.distanceMeters);
  final String id;
  final String name;
  final double distanceMeters;
}

class Strava {
  Strava(this.config,
      {http.Client? client, Random? rng, DateTime Function()? now, Duration pollEvery = const Duration(seconds: 2)})
      : _http = client ?? http.Client(),
        _rng = rng ?? Random.secure(),
        _now = now ?? DateTime.now,
        _pollEvery = pollEvery;

  final StravaConfig config;
  final http.Client _http;
  final Random _rng;
  final DateTime Function() _now;
  final Duration _pollEvery;

  /// Runs the browser sign-in. [openBrowser] opens the URL it is handed and
  /// returns the redirect's query (see `loopbackSignIn`).
  Future<StravaSession> signIn(
      Future<Map<String, String>> Function(Uri Function(Uri redirect) url) openBrowser) async {
    final state = base64Url.encode([for (var i = 0; i < 24; i++) _rng.nextInt(256)]);
    final q = await openBrowser((r) => Uri.parse(_authorize).replace(queryParameters: {
          'client_id': config.clientId,
          'redirect_uri': '$r',
          'response_type': 'code',
          'approval_prompt': 'auto',
          'scope': _scopes.join(','),
          'state': state,
        }));
    if (q['state'] != state) throw const StravaError('Strava sign-in failed: the reply did not match. Try again.');
    if (q['error'] != null) throw const StravaError('Strava sign-in was cancelled.');
    final code = q['code'];
    if (code == null) throw const StravaError('Strava sign-in failed: no code returned.');
    // The rider can untick permissions on Strava's page.
    final granted = (q['scope'] ?? '').split(',');
    if (!_scopes.every(granted.contains)) {
      throw const StravaError('Allow both "Upload your activities" and "View data about your private routes" to connect.');
    }
    return _session(await _token('token', {'code': code}));
  }

  /// New tokens for [s]. Throws [StravaError] with `signInAgain` when the
  /// refresh token is no longer accepted.
  Future<StravaSession> refresh(StravaSession s) async =>
      _session(await _token('refresh', {'refresh_token': s.refreshToken}), previous: s);

  /// Revokes the app's access. False if Strava did not confirm it.
  Future<bool> deauthorize(StravaSession s) async {
    try {
      final res = await _http.post(Uri.parse(_deauthorize), body: {'access_token': s.accessToken});
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Uploads a FIT ride and waits for Strava to process it. Returns the new
  /// activity id. [externalId] lets Strava spot the same ride sent twice.
  Future<int> uploadFit(String token, Uint8List fit,
      {required String name, required String externalId, Duration timeout = const Duration(minutes: 1)}) async {
    final req = http.MultipartRequest('POST', Uri.parse('$_api/uploads'))
      ..headers.addAll(_auth(token))
      ..fields.addAll({'data_type': 'fit', 'name': name, 'trainer': '1', 'external_id': externalId})
      ..files.add(http.MultipartFile.fromBytes('file', fit, filename: '$externalId.fit'));
    var upload = await _json(() async => http.Response.fromStream(await _http.send(req)));
    final deadline = _now().add(timeout);
    while (true) {
      final error = upload['error'];
      if (error is String && error.isNotEmpty) throw StravaError('Strava did not accept the ride: $error');
      final activity = upload['activity_id'];
      if (activity is int) return activity;
      if (_now().isAfter(deadline)) {
        throw const StravaError('Strava is still processing the ride; check Strava in a minute.');
      }
      await Future<void>.delayed(_pollEvery);
      upload = await _json(() => _http.get(Uri.parse('$_api/uploads/${upload['id_str'] ?? upload['id']}'),
          headers: _auth(token)));
    }
  }

  /// The athlete's saved routes, newest first.
  Future<List<StravaRoute>> routes(String token, int athleteId) async {
    final out = <StravaRoute>[];
    for (var page = 1;; page++) {
      final res = await _http.get(
          Uri.parse('$_api/athletes/$athleteId/routes?page=$page&per_page=100'),
          headers: _auth(token));
      final body = _decode(res);
      if (body is! List) throw const StravaError('Strava sent an unexpected route list.');
      for (final r in body) {
        if (r is! Map) continue;
        final id = r['id_str'] ?? r['id']?.toString();
        if (id is! String) continue;
        out.add(StravaRoute(id, (r['name'] as String?)?.trim().isNotEmpty == true ? r['name'] as String : 'Strava route',
            (r['distance'] as num?)?.toDouble() ?? 0));
      }
      if (body.length < 100) return out;
    }
  }

  /// Downloads [r] as a route to ride.
  Future<SavedRoute> route(String token, StravaRoute r) async {
    if (!RegExp(r'^\d+$').hasMatch(r.id)) throw const StravaError('Not a Strava route id.');
    final res = await _http.get(Uri.parse('$_api/routes/${r.id}/export_gpx'), headers: _auth(token));
    _check(res);
    return parseGpx(res.body, fallbackName: r.name);
  }

  Map<String, String> _auth(String token) => {'Authorization': 'Bearer $token'};

  Future<Map<String, Object?>> _json(Future<http.Response> Function() send) async {
    final http.Response res;
    try {
      res = await send();
    } catch (_) {
      throw const StravaError('Could not reach Strava. Check your connection.');
    }
    final body = _decode(res);
    if (body is! Map<String, Object?>) throw const StravaError('Strava sent an unexpected reply.');
    return body;
  }

  Object? _decode(http.Response res) {
    _check(res);
    try {
      return jsonDecode(res.body);
    } catch (_) {
      throw const StravaError('Strava sent an unexpected reply.');
    }
  }

  void _check(http.Response res) {
    if (res.statusCode == 401) {
      throw const StravaError('Your Strava connection expired. Connect again.', signInAgain: true);
    }
    if (res.statusCode == 429) throw const StravaError('Strava is busy (rate limit). Try again in 15 minutes.');
    if (res.statusCode >= 400) throw StravaError('Strava request failed (HTTP ${res.statusCode}).');
  }

  Future<Map<String, Object?>> _token(String path, Map<String, String> body) async {
    final http.Response res;
    try {
      res = await _http.post(config.tokenUrl.resolve(path),
          headers: {'content-type': 'application/json'}, body: jsonEncode(body));
    } catch (_) {
      throw const StravaError('Could not reach the Strava sign-in server. Check your connection.');
    }
    Map<String, Object?>? j;
    try {
      j = jsonDecode(res.body) as Map<String, Object?>;
    } catch (_) {}
    if (res.statusCode == 200 && j != null) return j;
    // Strava answers a bad code or refresh token with 400 / 401.
    if (res.statusCode == 400 || res.statusCode == 401) {
      throw path == 'refresh'
          ? const StravaError('Your Strava connection expired. Connect again.', signInAgain: true)
          : const StravaError('Strava did not accept the sign-in. Try again.');
    }
    throw StravaError('Strava sign-in failed (HTTP ${res.statusCode}).');
  }

  StravaSession _session(Map<String, Object?> j, {StravaSession? previous}) {
    final access = j['access_token'], refresh = j['refresh_token'], expires = j['expires_at'];
    final athlete = j['athlete'];
    final id = athlete is Map ? athlete['id'] : previous?.athleteId;
    if (access is! String || refresh is! String || expires is! int || id is! int) {
      throw const StravaError('Strava sign-in returned incomplete tokens.');
    }
    final name = athlete is Map
        ? [athlete['firstname'], athlete['lastname']].whereType<String>().join(' ').trim()
        : previous?.athleteName;
    return StravaSession(
      athleteId: id,
      athleteName: name == null || name.isEmpty ? null : name,
      accessToken: access,
      refreshToken: refresh,
      expiresAt: DateTime.fromMillisecondsSinceEpoch(expires * 1000),
    );
  }
}
