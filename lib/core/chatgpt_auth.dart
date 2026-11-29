import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

/// "Sign in with ChatGPT", open-source plan-usage flow: the rider's ChatGPT
/// plan pays for the coach. See developers.openai.com/siwc.
const _issuer = 'https://auth.openai.com';
const _authorize = '$_issuer/api/accounts/authorize';
const _token = '$_issuer/api/accounts/oauth/token';
const _resource = 'https://api.openai.com/v1';
const _planScope = 'chatgpt.tokens.use.direct';
const _scopes = 'openid profile email offline_access resource.invoke $_planScope';
const callbackPath = '/auth/callback';
const appNameHint = 'Indoor Cycling';

/// A signed-in ChatGPT account. [toJson] holds secrets: keychain only.
class ChatGptSession {
  const ChatGptSession({
    required this.clientId,
    required this.subject,
    required this.idToken,
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
    required this.planUsage,
    this.email,
  });

  final String clientId;
  final String subject;
  final String? email;
  final String idToken;
  final String accessToken;
  final String refreshToken;
  final DateTime expiresAt;

  /// Whether the rider allowed the app to spend their plan. Signed in
  /// without it, the coach cannot answer.
  final bool planUsage;

  Map<String, Object?> toJson() => {
        'client_id': clientId,
        'subject': subject,
        'email': email,
        'id_token': idToken,
        'access_token': accessToken,
        'refresh_token': refreshToken,
        'expires_at': expiresAt.toIso8601String(),
        'plan_usage': planUsage,
      };

  /// Null if [j] is not a usable session (stored data is never trusted).
  static ChatGptSession? fromJson(Object? j) {
    if (j is! Map) return null;
    final expires = DateTime.tryParse('${j['expires_at']}');
    final strings = ['client_id', 'subject', 'id_token', 'access_token', 'refresh_token'];
    if (expires == null || strings.any((k) => j[k] is! String)) return null;
    return ChatGptSession(
      clientId: j['client_id'] as String,
      subject: j['subject'] as String,
      email: j['email'] as String?,
      idToken: j['id_token'] as String,
      accessToken: j['access_token'] as String,
      refreshToken: j['refresh_token'] as String,
      expiresAt: expires,
      planUsage: j['plan_usage'] == true,
    );
  }
}

/// Sign-in or token trouble to show the rider.
class ChatGptAuthError implements Exception {
  const ChatGptAuthError(this.message, {this.signInAgain = false});
  final String message;

  /// The saved session is dead; the rider must sign in again.
  final bool signInAgain;
  @override
  String toString() => message;
}

String _b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

String _random(Random rng, [int bytes = 32]) =>
    _b64([for (var i = 0; i < bytes; i++) rng.nextInt(256)]);

/// A fresh host id: identifies this install to OpenAI, never the rider.
String newHostId([Random? rng]) {
  final r = rng ?? Random.secure();
  final b = [for (var i = 0; i < 16; i++) r.nextInt(256)];
  b[6] = (b[6] & 0x0f) | 0x40; // version 4
  b[8] = (b[8] & 0x3f) | 0x80; // RFC 4122 variant
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return 'urn:uuid:${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

Map<String, Object?> _jwtPayload(String jwt) {
  final parts = jwt.split('.');
  if (parts.length != 3) throw const FormatException('Not a JWT');
  return jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))))
      as Map<String, Object?>;
}

class ChatGptAuth {
  ChatGptAuth({http.Client? client, Random? rng, DateTime Function()? now})
      : _http = client ?? http.Client(),
        _rng = rng ?? Random.secure(),
        _now = now ?? DateTime.now;

  final http.Client _http;
  final Random _rng;
  final DateTime Function() _now;

  /// Runs the browser sign-in. [openBrowser] opens the URL it is handed and
  /// returns the redirect's query (see `loopbackSignIn`). [clientId] is the
  /// id OpenAI issued on an earlier sign-in, if any; [previous] the last
  /// session, to skip the account picker.
  Future<ChatGptSession> signIn({
    required String hostId,
    required Future<Map<String, String>> Function(Uri Function(Uri redirect) url) openBrowser,
    String? clientId,
    ChatGptSession? previous,
  }) async {
    final state = _random(_rng);
    final nonce = _random(_rng);
    final verifier = _random(_rng, 48); // 64 chars, within 43-128
    final challenge = _b64(sha256.convert(ascii.encode(verifier)).bytes);
    late Uri redirect;

    final q = await openBrowser((r) {
      redirect = r;
      return Uri.parse(_authorize).replace(queryParameters: {
        'client_id': clientId ?? 'dynamic_agent_client',
        if (clientId == null) 'agent_name_hint': appNameHint,
        'ext_agent_host_id': hostId,
        if (clientId != null && previous != null) 'id_token_hint': previous.idToken,
        if (clientId != null && previous?.email != null) 'login_hint': previous!.email!,
        'response_type': 'code',
        'redirect_uri': '$r',
        'scope': _scopes,
        'resource': _resource,
        'state': state,
        'nonce': nonce,
        'code_challenge_method': 'S256',
        'code_challenge': challenge,
      });
    });

    if (q['state'] != state) throw const ChatGptAuthError('Sign-in failed: the reply did not match. Try again.');
    if (q['error'] != null) throw const ChatGptAuthError('Sign-in was cancelled.');
    final code = q['code'];
    if (code == null) throw const ChatGptAuthError('Sign-in failed: no code returned.');
    final issued = q['client_id'];
    if (clientId == null && issued == null) {
      throw const ChatGptAuthError('Sign-in did not finish registering the app. Try again.');
    }
    if (clientId != null && issued != null && issued != clientId) {
      throw const ChatGptAuthError('Sign-in returned a different app registration. Try again.');
    }
    final id = clientId ?? issued!;

    final body = await _post({
      'grant_type': 'authorization_code',
      'client_id': id,
      'code': code,
      'code_verifier': verifier,
      'redirect_uri': '$redirect',
      'resource': _resource,
    });
    return _session(body, id, nonce: nonce, previous: previous);
  }

  /// New tokens for [s]. Throws [ChatGptAuthError] with `signInAgain` when
  /// the refresh token is no longer accepted.
  Future<ChatGptSession> refresh(ChatGptSession s) async {
    final body = await _post({
      'grant_type': 'refresh_token',
      'client_id': s.clientId,
      'refresh_token': s.refreshToken,
      'resource': _resource,
    });
    return _session(body, s.clientId, previous: s);
  }

  /// Revokes [s]'s refresh token. False if OpenAI did not confirm it.
  Future<bool> revoke(ChatGptSession s) async {
    try {
      final disco = await _http.get(Uri.parse('$_issuer/.well-known/openid-configuration'));
      final url = (jsonDecode(disco.body) as Map)['revocation_endpoint'] as String;
      final res = await _http.post(Uri.parse(url), body: {
        'token': s.refreshToken,
        'token_type_hint': 'refresh_token',
        'client_id': s.clientId,
      });
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, Object?>> _post(Map<String, String> form) async {
    final http.Response res;
    try {
      res = await _http.post(Uri.parse(_token), body: form);
    } catch (_) {
      throw const ChatGptAuthError('Could not reach OpenAI. Check your connection.');
    }
    Map<String, Object?>? body;
    try {
      body = jsonDecode(res.body) as Map<String, Object?>;
    } catch (_) {}
    if (res.statusCode == 200 && body != null) return body;
    final err = body?['error'];
    const dead = {
      'invalid_grant', 'invalid_refresh_token', 'token_expired', 'refresh_token_expired',
      'refresh_token_invalidated', 'refresh_token_reused',
    };
    if (dead.contains(err)) {
      throw const ChatGptAuthError('Your ChatGPT sign-in expired. Sign in again.', signInAgain: true);
    }
    throw ChatGptAuthError('OpenAI sign-in failed (${err ?? 'HTTP ${res.statusCode}'}).');
  }

  ChatGptSession _session(Map<String, Object?> body, String clientId,
      {String? nonce, ChatGptSession? previous}) {
    final access = body['access_token'];
    final refresh = body['refresh_token'] ?? previous?.refreshToken;
    final idToken = (body['id_token'] ?? previous?.idToken) as String?;
    if (access is! String || refresh is! String || idToken == null) {
      throw const ChatGptAuthError('OpenAI sign-in returned incomplete tokens.');
    }
    // The ID token came straight from OpenAI's token endpoint over TLS, which
    // OpenID Connect accepts in place of checking its signature (Core 3.1.3.7).
    final claims = _jwtPayload(idToken);
    final aud = claims['aud'];
    final exp = claims['exp'];
    final fresh = body['id_token'] != null;
    if (claims['iss'] != _issuer ||
        !(aud == clientId || (aud is List && aud.contains(clientId))) ||
        (nonce != null && claims['nonce'] != nonce) ||
        (fresh && exp is num && exp * 1000 < _now().millisecondsSinceEpoch - 60000)) {
      throw const ChatGptAuthError('OpenAI sign-in could not be verified. Try again.');
    }
    final subject = claims['sub'] as String?;
    if (subject == null || (previous != null && previous.subject != subject)) {
      throw const ChatGptAuthError('Signed in as a different ChatGPT account than before.');
    }
    final scope = body['scope'] as String? ?? (_jwtPayload(access)['scope'] as String? ?? '');
    final seconds = (body['expires_in'] as num?)?.toInt() ?? 3600;
    return ChatGptSession(
      clientId: clientId,
      subject: subject,
      email: claims['email'] as String? ?? previous?.email,
      idToken: idToken,
      accessToken: access,
      refreshToken: refresh,
      expiresAt: _now().add(Duration(seconds: seconds)),
      planUsage: scope.split(' ').contains(_planScope),
    );
  }
}
