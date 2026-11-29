import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'coach_client.dart';

/// Talks to the OpenAI Responses API on the rider's ChatGPT plan ("Sign in
/// with ChatGPT"). That route requires `store: false` and streaming, so the
/// whole conversation is resent each turn.
class OpenAiClient implements CoachModel {
  OpenAiClient(this.accessToken, {http.Client? client}) : _http = client ?? http.Client();

  /// A current access token (refreshed by the caller as needed).
  final Future<String> Function() accessToken;
  final http.Client _http;
  String? _model;

  static const _api = 'https://api.openai.com/v1';
  static const _maxToolRounds = 8;

  @override
  Future<List<Map<String, Object?>>> reply(
    List<Map<String, Object?>> messages, {
    required String system,
    required List<CoachTool> tools,
  }) async {
    final convo = [...messages];
    _model ??= await _pickModel();
    for (var round = 0; round < _maxToolRounds; round++) {
      final output = await _respond(convo, system, tools);
      convo.addAll(output);
      final calls = output.where((i) => i['type'] == 'function_call').toList();
      if (calls.isEmpty) return convo;
      for (final c in calls) {
        Object? args;
        try {
          args = jsonDecode(c['arguments'] as String? ?? '{}');
        } catch (_) {}
        final (out, _) = args is Map || args == null
            ? runCoachTool(tools, c['name'], args)
            : ('Arguments were not a JSON object', false);
        convo.add({
          'type': 'function_call_output',
          'call_id': c['call_id'],
          if (c['namespace'] != null) 'namespace': c['namespace'],
          'output': out,
        });
      }
    }
    throw const CoachError('The coach kept calling tools without answering. Try a narrower question.');
  }

  /// The first model the account lists, in OpenAI's order.
  Future<String> _pickModel() async {
    final res = await _call(() async => _http.get(Uri.parse('$_api/models'),
        headers: {'authorization': 'Bearer ${await accessToken()}'}));
    final body = await res.stream.bytesToString();
    final models = ((jsonDecode(body) as Map)['models'] as List?) ?? const [];
    for (final m in models.cast<Map>()) {
      if (m['visibility'] == 'list' && m['slug'] is String) return m['slug'] as String;
    }
    throw const CoachError('Your ChatGPT plan offers no model this app can use.');
  }

  Future<List<Map<String, Object?>>> _respond(
      List<Map<String, Object?>> convo, String system, List<CoachTool> tools) async {
    final req = http.Request('POST', Uri.parse('$_api/responses'))
      ..headers['content-type'] = 'application/json'
      ..headers['authorization'] = 'Bearer ${await accessToken()}'
      ..body = jsonEncode({
        'model': _model,
        'instructions': system,
        // Item ids point at stored items, and nothing is stored on this route.
        'input': [for (final i in convo) Map.of(i)..remove('id')],
        // This route wants function tools grouped in a namespace.
        'tools': [
          {
            'type': 'namespace',
            'name': 'rides',
            'description': "The rider's saved rides and profile.",
            'tools': [
              for (final t in tools)
                {'type': 'function', 'name': t.name, 'description': t.description, 'parameters': t.schema},
            ],
          }
        ],
        'include': ['reasoning.encrypted_content'],
        'store': false,
        'stream': true,
      });
    final res = await _call(() => _http.send(req));

    final items = <Map<String, Object?>>[];
    try {
      await for (final line in res.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .timeout(const Duration(minutes: 2))) {
        if (!line.startsWith('data:')) continue;
        final data = line.substring(5).trim();
        if (data.isEmpty || data == '[DONE]') continue;
        final e = jsonDecode(data) as Map<String, Object?>;
        switch (e['type']) {
          case 'response.output_item.done':
            items.add((e['item'] as Map).cast<String, Object?>());
          case 'response.completed':
            return items;
          case 'response.failed' || 'response.incomplete' || 'error':
            final err = ((e['response'] as Map?)?['error'] ?? e['error'] ?? e) as Map;
            throw _error(err['code'] as String?, err['message'] as String?);
        }
      }
    } on TimeoutException {
      throw const CoachError('The answer stopped arriving. Try again.');
    } on FormatException {
      throw const CoachError('OpenAI sent a reply the app could not read. Try again.');
    }
    throw const CoachError('The answer was cut off. Try again.');
  }

  /// Sends a request; any non-200 becomes a [CoachError].
  Future<http.StreamedResponse> _call(Future<http.BaseResponse> Function() send) async {
    final http.BaseResponse res;
    try {
      res = await send().timeout(const Duration(minutes: 1));
    } on CoachError {
      rethrow;
    } catch (_) {
      throw const CoachError('Could not reach OpenAI. Check your connection.');
    }
    final streamed = res is http.StreamedResponse
        ? res
        : http.StreamedResponse(Stream.value((res as http.Response).bodyBytes), res.statusCode);
    if (streamed.statusCode == 200) return streamed;

    final text = await streamed.stream.bytesToString();
    String? code, message;
    try {
      final body = jsonDecode(text) as Map;
      final err = body['error'];
      if (err is Map) {
        code = err['code'] as String?;
        message = err['message'] as String?;
      } else {
        message = body['detail'] as String?; // this route's admission errors
      }
    } catch (_) {}
    if (code != null) throw _error(code, message);
    throw CoachError(switch (streamed.statusCode) {
      401 => 'OpenAI did not accept your ChatGPT sign-in. Sign in again in Preferences.',
      403 => 'OpenAI blocked the request${message == null ? '' : ': $message'}',
      429 => 'Your ChatGPT plan is out of usage for now.',
      >= 500 => 'OpenAI is busy right now. Try again shortly.',
      _ => 'Request failed: ${message ?? 'HTTP ${streamed.statusCode}'}',
    }, usageLimit: streamed.statusCode == 429);
  }

  static CoachError _error(String? code, String? message) => switch (code) {
        'subscription_sharing_usage_limit_exceeded' =>
          const CoachError('Your ChatGPT plan is out of usage for now.', usageLimit: true),
        'subscription_sharing_user_not_eligible' =>
          const CoachError('Your ChatGPT plan cannot be used in other apps. Plus or Pro is needed.'),
        'subscription_sharing_usage_unavailable' || 'subscription_sharing_user_unavailable' =>
          const CoachError('ChatGPT plan usage is unavailable right now. Try again shortly.'),
        'subscription_sharing_invalid_user' =>
          const CoachError('OpenAI did not accept your ChatGPT sign-in. Sign in again in Preferences.'),
        _ => CoachError('OpenAI could not answer (${code ?? 'unknown error'})'
            '${message == null ? '' : ': $message'}'),
      };
}
