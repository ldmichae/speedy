import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'chatgpt_auth.dart' show appNameHint;
import 'coach_client.dart';

/// OpenRouter: one account, many models (Qwen, Mistral, Llama, ...), some
/// free. Riders connect with OpenRouter's sign-in, which hands the app a key
/// on their account. See openrouter.ai/docs/use-cases/oauth-pkce.
const _api = 'https://openrouter.ai/api/v1';
const openRouterCallbackPath = '/callback';
const openRouterKeysUrl = 'https://openrouter.ai/settings/keys';

/// Who is calling, for OpenRouter's app attribution.
const _attribution = {
  'HTTP-Referer': 'https://github.com/ldmichae/speedy',
  'X-OpenRouter-Title': appNameHint,
};

String _b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

/// Runs OpenRouter's browser sign-in and returns the rider's new key.
/// [openBrowser] opens the URL it is handed and returns the redirect query.
Future<String> openRouterSignIn({
  required Future<Map<String, String>> Function(Uri Function(Uri redirect) url) openBrowser,
  http.Client? client,
  Random? rng,
}) async {
  final r = rng ?? Random.secure();
  String random() => _b64([for (var i = 0; i < 32; i++) r.nextInt(256)]);
  final verifier = random();
  final state = random();
  final q = await openBrowser((redirect) => Uri.parse('https://openrouter.ai/auth').replace(queryParameters: {
        'callback_url': '$redirect',
        'code_challenge': _b64(sha256.convert(ascii.encode(verifier)).bytes),
        'code_challenge_method': 'S256',
        'state': state,
        'key_label': appNameHint,
      }));
  if (q['error'] != null) throw const CoachError('OpenRouter sign-in was cancelled.');
  if (q['state'] != state) throw const CoachError('OpenRouter sign-in failed: the reply did not match. Try again.');
  final code = q['code'];
  if (code == null) throw const CoachError('OpenRouter sign-in failed: no code returned.');

  final http.Response res;
  try {
    res = await (client ?? http.Client()).post(
      Uri.parse('$_api/auth/keys'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode({'code': code, 'code_verifier': verifier, 'code_challenge_method': 'S256'}),
    );
  } catch (_) {
    throw const CoachError('Could not reach OpenRouter. Check your connection.');
  }
  final key = res.statusCode == 200 ? (jsonDecode(res.body) as Map)['key'] : null;
  if (key is! String) throw CoachError('OpenRouter sign-in failed (HTTP ${res.statusCode}). Try again.');
  return key;
}

/// A model the coach can use: it must support tool calling.
typedef OpenRouterModel = ({String id, String name, bool free});

/// Tool-capable models, free ones first, otherwise in OpenRouter's order.
Future<List<OpenRouterModel>> openRouterModels(String key, {http.Client? client}) async {
  final res = await (client ?? http.Client()).get(
    Uri.parse('$_api/models?supported_parameters=tools'),
    headers: {'authorization': 'Bearer $key', ..._attribution},
  );
  if (res.statusCode != 200) throw CoachError('Could not list OpenRouter models (HTTP ${res.statusCode}).');
  final models = [
    for (final m in (((jsonDecode(res.body) as Map)['data'] as List?) ?? const []).cast<Map>())
      if (m['id'] is String)
        (id: m['id'] as String, name: (m['name'] ?? m['id']) as String, free: (m['id'] as String).endsWith(':free')),
  ];
  final free = models.where((m) => m.free);
  return [...free, ...models.where((m) => !m.free)];
}

/// Talks to OpenRouter's chat completions with the rider's key.
/// shortcut: no streaming, the reply appears whole; stream if answers feel slow.
class OpenRouterClient implements CoachModel {
  OpenRouterClient(this.key, {this.model, http.Client? client}) : _http = client ?? http.Client();

  final String key;

  /// The chosen model; null picks the first free tool-capable one.
  String? model;
  final http.Client _http;
  static const _maxToolRounds = 8;

  @override
  Future<List<Map<String, Object?>>> reply(
    List<Map<String, Object?>> messages, {
    required String system,
    required List<CoachTool> tools,
  }) async {
    final convo = [...messages];
    if (model == null) {
      final models = await openRouterModels(key, client: _http);
      if (models.isEmpty) throw const CoachError('OpenRouter lists no model that can use the ride tools.');
      model = models.first.id;
    }
    for (var round = 0; round < _maxToolRounds; round++) {
      final message = await _complete(convo, system, tools);
      convo.add(message);
      final calls = ((message['tool_calls'] as List?) ?? const []).cast<Map>();
      if (calls.isEmpty) return convo;
      for (final c in calls) {
        final fn = (c['function'] as Map?) ?? const {};
        Object? args;
        try {
          args = jsonDecode(fn['arguments'] as String? ?? '{}');
        } catch (_) {}
        final (out, _) = args is Map || args == null
            ? runCoachTool(tools, fn['name'], args)
            : ('Arguments were not a JSON object', false);
        convo.add({'role': 'tool', 'tool_call_id': c['id'], 'content': out});
      }
    }
    throw const CoachError('The coach kept calling tools without answering. Try a narrower question.');
  }

  Future<Map<String, Object?>> _complete(
      List<Map<String, Object?>> convo, String system, List<CoachTool> tools) async {
    final http.Response res;
    try {
      res = await _http
          .post(
            Uri.parse('$_api/chat/completions'),
            headers: {
              'authorization': 'Bearer $key',
              'content-type': 'application/json',
              ..._attribution,
            },
            body: jsonEncode({
              'model': model,
              'messages': [
                {'role': 'system', 'content': system},
                ...convo,
              ],
              'tools': [
                for (final t in tools)
                  {
                    'type': 'function',
                    'function': {'name': t.name, 'description': t.description, 'parameters': t.schema},
                  }
              ],
            }),
          )
          .timeout(const Duration(minutes: 5));
    } catch (_) {
      throw const CoachError('Could not reach OpenRouter. Check your connection.');
    }

    Map<String, Object?>? body;
    try {
      body = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, Object?>;
    } catch (_) {}
    final choices = body?['choices'];
    final choice = choices is List && choices.isNotEmpty ? choices.first as Map : null;
    // Errors can also arrive with HTTP 200, on the body or on the choice.
    final err = (body?['error'] ?? choice?['error']) as Map?;
    if (res.statusCode != 200 || err != null || choice?['finish_reason'] == 'error') {
      final message = err?['message'] as String?;
      throw CoachError(switch (res.statusCode) {
        401 => 'OpenRouter did not accept the key. Connect again in Preferences.',
        402 => 'Your OpenRouter account is out of credit. Add credit or pick a free model.',
        429 => 'OpenRouter rate limit reached. Free models allow 50 requests a day '
            '(1,000 once you have bought \$10 of credit), and a question can take several.',
        >= 500 => 'The model is unavailable right now. Try again or pick another model.',
        _ => 'OpenRouter could not answer${message == null ? '' : ': $message'}',
      });
    }
    final message = (choice?['message'] as Map?)?.cast<String, Object?>();
    if (message == null) throw const CoachError('OpenRouter sent a reply the app could not read.');
    return {
      'role': 'assistant',
      'content': message['content'],
      if (message['tool_calls'] != null) 'tool_calls': message['tool_calls'],
    };
  }
}
