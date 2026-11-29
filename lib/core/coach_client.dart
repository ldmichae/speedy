import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// A function Claude may call: its JSON schema, and what runs locally.
/// [run] throws (any error) for bad input; Claude sees the message.
class CoachTool {
  const CoachTool(this.name, this.description, this.schema, this.run);
  final String name;
  final String description;
  final Map<String, Object?> schema;
  final Object? Function(Map<String, Object?> input) run;

  Map<String, Object?> toJson() =>
      {'name': name, 'description': description, 'input_schema': schema};
}

/// Runs the tool called [name] on [input]: its JSON result, or the error
/// text with false. The model sees either.
(String, bool) runCoachTool(List<CoachTool> tools, Object? name, Object? input) {
  try {
    final tool = tools.firstWhere((t) => t.name == name,
        orElse: () => throw ArgumentError('Unknown tool $name'));
    return (jsonEncode(tool.run((input as Map?)?.cast<String, Object?>() ?? const {})), true);
  } catch (e) {
    return ('$e', false);
  }
}

/// A failure to show the rider; the conversation is left as it was.
class CoachError implements Exception {
  const CoachError(this.message, {this.usageLimit = false});
  final String message;

  /// The rider's ChatGPT plan is out of usage: offer its usage page.
  final bool usageLimit;
  @override
  String toString() => message;
}

/// A model the coach can talk to. Each keeps the conversation in its own
/// API's format; the UI only reads the text out of it.
abstract interface class CoachModel {
  /// Sends [messages] (ending with the rider's turn) and runs any tools the
  /// model calls until it answers. Returns [messages] plus every new turn.
  Future<List<Map<String, Object?>>> reply(
    List<Map<String, Object?>> messages, {
    required String system,
    required List<CoachTool> tools,
  });
}

/// Talks to the Claude Messages API with the rider's own key.
/// shortcut: no streaming, the reply appears whole; stream if answers feel slow.
class CoachClient implements CoachModel {
  CoachClient(this.apiKey, {http.Client? client}) : _http = client ?? http.Client();

  final String apiKey;
  final http.Client _http;

  static const model = 'claude-opus-5-5';
  static const _maxToolRounds = 8;

  /// New turns are appended unchanged: thinking blocks must go back as they came.
  @override
  Future<List<Map<String, Object?>>> reply(
    List<Map<String, Object?>> messages, {
    required String system,
    required List<CoachTool> tools,
  }) async {
    final convo = [...messages];
    for (var round = 0; round < _maxToolRounds; round++) {
      final res = await _send(convo, system, tools);
      final content = (res['content'] as List?) ?? const [];
      final stop = res['stop_reason'];
      if (stop == 'refusal') {
        throw const CoachError('Claude declined to answer that. Try rephrasing.');
      }
      convo.add({'role': 'assistant', 'content': content});
      if (stop != 'tool_use') return convo;

      final results = [
        for (final b in content.cast<Map<String, Object?>>())
          if (b['type'] == 'tool_use') _runTool(b, tools),
      ];
      convo.add({'role': 'user', 'content': results});
    }
    throw const CoachError('Claude kept calling tools without answering. Try a narrower question.');
  }

  Map<String, Object?> _runTool(Map<String, Object?> call, List<CoachTool> tools) {
    final (out, ok) = runCoachTool(tools, call['name'], call['input']);
    return {
      'type': 'tool_result',
      'tool_use_id': call['id'],
      'content': out,
      if (!ok) 'is_error': true,
    };
  }

  Future<Map<String, Object?>> _send(
      List<Map<String, Object?>> messages, String system, List<CoachTool> tools) async {
    final http.Response res;
    try {
      res = await _http
          .post(
            Uri.parse('https://api.anthropic.com/v1/messages'),
            headers: {
              'content-type': 'application/json',
              'x-api-key': apiKey,
              'anthropic-version': '2026-10-21',
              'anthropic-beta': 'server-side-fallback-2026-07-01',
            },
            body: jsonEncode({
              'model': model,
              'max_tokens': 16000,
              'system': system,
              'tools': [for (final t in tools) t.toJson()],
              'messages': messages,
              'output_config': {'effort': 'low'},
              'cache_control': {'type': 'ephemeral'},
              // Rerun on another model if a safety classifier declines.
              'fallbacks': 'default',
            }),
          )
          .timeout(const Duration(minutes: 5));
    } on TimeoutException {
      throw const CoachError('Claude took too long to answer. Try again.');
    } catch (_) {
      throw const CoachError('Could not reach Anthropic. Check your connection.');
    }

    Map<String, Object?>? body;
    try {
      body = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, Object?>;
    } catch (_) {}
    if (res.statusCode == 200 && body != null) return body;

    final detail = ((body?['error'] as Map?)?['message'] as String?) ?? 'HTTP ${res.statusCode}';
    throw CoachError(switch (res.statusCode) {
      401 => 'Anthropic rejected the API key. Check it in Preferences.',
      403 => 'This API key is not allowed to do that: $detail',
      429 => 'Rate limited by Anthropic. Wait a moment and try again.',
      >= 500 => 'Anthropic is having trouble right now. Try again shortly.',
      _ => 'Request failed: $detail',
    });
  }
}
