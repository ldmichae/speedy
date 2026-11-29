import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/chatgpt_auth.dart';
import '../core/coach_client.dart';
import '../core/coach_tools.dart';
import '../core/loopback_sign_in.dart';
import '../core/openai_client.dart';
import '../core/openrouter.dart';
import '../core/prefs.dart';
import 'plan_controller.dart';
import 'ride_history_provider.dart';
import 'rider_profile_controller.dart';

/// Where secrets live: the system keychain / credential store.
final secureStorageProvider =
    Provider<FlutterSecureStorage>((ref) => const FlutterSecureStorage());

/// Keychains fail on some setups (unsigned macOS builds, restored Android
/// backups). A failed read means "nothing saved"; the rider signs in again.
Future<String?> _readSecret(Ref ref, String key) async {
  try {
    final v = await ref.read(secureStorageProvider).read(key: key);
    return (v == null || v.isEmpty) ? null : v;
  } catch (_) {
    return null;
  }
}

/// False if the keychain refused; the value then lasts until the app closes.
Future<bool> _writeSecret(Ref ref, String key, String? value) async {
  try {
    final s = ref.read(secureStorageProvider);
    value == null ? await s.delete(key: key) : await s.write(key: key, value: value);
    return true;
  } catch (_) {
    return false;
  }
}

/// Which service answers the coach's questions.
enum CoachVendor {
  chatgpt('ChatGPT'),
  openrouter('OpenRouter'),
  claude('Claude');

  const CoachVendor(this.label);
  final String label;
}

final coachVendorProvider =
    NotifierProvider<CoachVendorController, CoachVendor>(CoachVendorController.new);

class CoachVendorController extends PersistedNotifier<CoachVendor> {
  static const _key = 'coachVendor';

  @override
  CoachVendor get defaults => CoachVendor.chatgpt;

  @override
  CoachVendor? read(SharedPreferences p) =>
      CoachVendor.values.where((v) => v.name == p.getString(_key)).firstOrNull;

  @override
  Future<void> write(SharedPreferences p, CoachVendor v) => p.setString(_key, v.name);

  void set(CoachVendor v) => put(v);
}

/// The rider's Anthropic API key.
final apiKeyProvider = AsyncNotifierProvider<ApiKeyController, String?>(
    () => ApiKeyController('anthropicApiKey'));

/// The key OpenRouter's sign-in gave the app, on the rider's account.
final openRouterKeyProvider = AsyncNotifierProvider<ApiKeyController, String?>(
    () => ApiKeyController('openrouterApiKey'));

/// Opens OpenRouter's sign-in and waits for its redirect; replaced in tests.
/// OpenRouter documents localhost (any port) for desktop apps, not 127.0.0.1.
final openRouterBrowserProvider =
    Provider<Future<Map<String, String>> Function(Uri Function(Uri) url)>((ref) => (url) =>
        loopbackSignIn(url, service: 'OpenRouter', path: openRouterCallbackPath, host: 'localhost'));

/// The OpenRouter model the rider picked; null means the first free one.
final openRouterModelProvider =
    NotifierProvider<OpenRouterModelController, String?>(OpenRouterModelController.new);

class OpenRouterModelController extends PersistedNotifier<String?> {
  static const _key = 'openrouterModel';

  @override
  String? get defaults => null;

  @override
  String? read(SharedPreferences p) => p.getString(_key);

  @override
  Future<void> write(SharedPreferences p, String? v) =>
      v == null ? p.remove(_key) : p.setString(_key, v);

  void set(String? id) => put(id);
}

/// Tool-capable OpenRouter models for the picker; empty until connected.
final openRouterModelsProvider = FutureProvider<List<OpenRouterModel>>((ref) async {
  final key = await ref.watch(openRouterKeyProvider.future);
  return key == null ? const [] : openRouterModels(key);
});

/// A secret kept in the keychain under one name.
class ApiKeyController extends AsyncNotifier<String?> {
  ApiKeyController(this._key);
  final String _key;

  @override
  Future<String?> build() => _readSecret(ref, _key);

  /// Uses [key] from now on (null removes it). False if it could not be
  /// stored, so it lasts only until the app closes.
  Future<bool> set(String? key) async {
    final k = key?.trim();
    state = AsyncData((k == null || k.isEmpty) ? null : k);
    return _writeSecret(ref, _key, state.value);
  }
}

/// The ChatGPT sign-in steps; replaced in tests.
final chatGptAuthProvider = Provider<ChatGptAuth>((ref) => ChatGptAuth());

/// Opens the sign-in page and waits for its redirect; replaced in tests.
final chatGptBrowserProvider =
    Provider<Future<Map<String, String>> Function(Uri Function(Uri) url)>(
        (ref) => (url) => loopbackSignIn(url, service: 'ChatGPT', path: callbackPath));

final chatGptSessionProvider =
    AsyncNotifierProvider<ChatGptSessionController, ChatGptSession?>(ChatGptSessionController.new);

/// The signed-in ChatGPT account, if any. The app's registration with
/// OpenAI (client id) and this install's host id are kept across sign-outs,
/// as OpenAI asks.
class ChatGptSessionController extends AsyncNotifier<ChatGptSession?> {
  static const _sessionKey = 'chatgptSession';
  static const _clientIdKey = 'chatgptClientId';
  static const _hostIdKey = 'chatgptHostId';
  String? _hostIdFallback;
  Future<ChatGptSession>? _refreshing;

  @override
  Future<ChatGptSession?> build() async {
    final raw = await _readSecret(ref, _sessionKey);
    if (raw == null) return null;
    try {
      return ChatGptSession.fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  String get _hostId {
    final p = ref.read(prefsProvider);
    var id = p?.getString(_hostIdKey) ?? _hostIdFallback;
    if (id == null) {
      id = newHostId();
      p?.setString(_hostIdKey, id).catchError((_) => false);
      _hostIdFallback = id;
    }
    return id;
  }

  /// Opens ChatGPT's sign-in in the browser. True if the session could be
  /// saved; false if it lasts only until the app closes. Throws
  /// [ChatGptAuthError] (or StateError from the browser step) on failure.
  Future<bool> signIn() async {
    final p = ref.read(prefsProvider);
    final s = await ref.read(chatGptAuthProvider).signIn(
          hostId: _hostId,
          openBrowser: ref.read(chatGptBrowserProvider),
          clientId: p?.getString(_clientIdKey) ?? state.value?.clientId,
          previous: state.value,
        );
    await p?.setString(_clientIdKey, s.clientId).catchError((_) => false);
    return _save(s);
  }

  /// Revokes and forgets the session. False if OpenAI did not confirm the
  /// revocation (the app forgets it anyway).
  Future<bool> signOut() async {
    final s = state.value;
    state = const AsyncData(null);
    await _writeSecret(ref, _sessionKey, null);
    return s == null || await ref.read(chatGptAuthProvider).revoke(s);
  }

  /// A current access token, refreshed when within five minutes of expiry.
  /// One refresh at a time: OpenAI ends the session if a used refresh token
  /// is sent again.
  Future<String> accessToken() async {
    final s = state.value ?? await future;
    if (s == null) throw const ChatGptAuthError('Not signed in to ChatGPT.', signInAgain: true);
    if (s.expiresAt.isAfter(DateTime.now().add(const Duration(minutes: 5)))) {
      return s.accessToken;
    }
    final pending = _refreshing ??= () async {
      try {
        final fresh = await ref.read(chatGptAuthProvider).refresh(s);
        await _save(fresh);
        return fresh;
      } on ChatGptAuthError catch (e) {
        if (e.signInAgain) {
          state = const AsyncData(null);
          await _writeSecret(ref, _sessionKey, null);
        }
        rethrow;
      } finally {
        _refreshing = null;
      }
    }();
    return (await pending).accessToken;
  }

  Future<bool> _save(ChatGptSession s) async {
    state = AsyncData(s);
    return _writeSecret(ref, _sessionKey, jsonEncode(s.toJson()));
  }
}

/// Builds the model client for a vendor; replaced in tests.
final coachModelProvider = Provider<CoachModel? Function(CoachVendor)>((ref) => (vendor) {
      switch (vendor) {
        case CoachVendor.claude:
          final key = ref.read(apiKeyProvider).value;
          return key == null ? null : CoachClient(key);
        case CoachVendor.chatgpt:
          final s = ref.read(chatGptSessionProvider).value;
          if (s == null || !s.planUsage) return null;
          return OpenAiClient(ref.read(chatGptSessionProvider.notifier).accessToken);
        case CoachVendor.openrouter:
          final key = ref.read(openRouterKeyProvider).value;
          return key == null ? null : OpenRouterClient(key, model: ref.read(openRouterModelProvider));
      }
    });

class CoachState {
  const CoachState({this.messages = const [], this.busy = false, this.error, this.usageLimit = false});

  /// The whole API conversation, tool turns included, in the vendor's format.
  final List<Map<String, Object?>> messages;
  final bool busy;
  final String? error;

  /// The error is the ChatGPT plan's usage limit.
  final bool usageLimit;
}

final coachProvider = NotifierProvider<CoachController, CoachState>(CoachController.new);

/// One conversation, kept until the app closes, the rider clears it, or the
/// vendor changes (each keeps history in its own format).
class CoachController extends Notifier<CoachState> {
  @override
  CoachState build() {
    ref.watch(coachVendorProvider);
    return const CoachState();
  }

  /// Sends [text]. False if it was not sent (no credentials, busy) or failed,
  /// in which case the conversation is unchanged and [CoachState.error] says why.
  Future<bool> send(String text) async {
    final model = ref.read(coachModelProvider)(ref.read(coachVendorProvider));
    if (model == null || state.busy || text.trim().isEmpty) return false;
    final before = state.messages;
    final asked = [
      ...before,
      {'role': 'user', 'content': text.trim()},
    ];
    state = CoachState(messages: asked, busy: true);
    try {
      final rides = await ref.read(rideHistoryProvider.future);
      final convo = await model.reply(
        asked,
        system: coachSystemPrompt,
        tools: rideTools(
          rides: rides,
          ftp: ref.read(ftpProvider),
          profile: ref.read(riderProfileProvider),
          now: DateTime.now(),
        ),
      );
      state = CoachState(messages: convo);
      return true;
    } catch (e) {
      state = CoachState(
        messages: before,
        error: switch (e) {
          CoachError() => e.message,
          ChatGptAuthError() => e.message,
          _ => 'Something went wrong: $e',
        },
        usageLimit: e is CoachError && e.usageLimit,
      );
      return false;
    }
  }

  void clear() => state = const CoachState();
}
