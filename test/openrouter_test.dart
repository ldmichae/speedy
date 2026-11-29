import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:indoor_cycling/core/coach_client.dart';
import 'package:indoor_cycling/core/openrouter.dart';
import 'package:indoor_cycling/ui/coach_screen.dart';

http.Response json(Object body, [int status = 200]) => http.Response(jsonEncode(body), status);

final modelList = {
  'data': [
    {'id': 'openai/gpt-x', 'name': 'GPT X'},
    {'id': 'qwen/qwen-9:free', 'name': 'Qwen 9 (free)'},
  ]
};

void main() {
  group('sign in', () {
    late Uri authUrl;
    late Map<String, Object?> exchange;
    final client = MockClient((req) async {
      exchange = jsonDecode(req.body) as Map<String, Object?>;
      return json({'key': 'sk-or-v1-abc', 'user_id': 'u'});
    });

    Future<Map<String, String>> Function(Uri Function(Uri)) browser(
            Map<String, String> Function(Map<String, String> q) reply) =>
        (url) async {
          authUrl = url(Uri.parse('http://localhost:5555/callback'));
          return reply(authUrl.queryParameters);
        };

    test('exchanges the code with the PKCE verifier for a key', () async {
      final key = await openRouterSignIn(
          client: client, openBrowser: browser((q) => {'code': 'c1', 'state': q['state']!}));
      expect(key, 'sk-or-v1-abc');
      final q = authUrl.queryParameters;
      expect(authUrl.host, 'openrouter.ai');
      expect(q['callback_url'], 'http://localhost:5555/callback');
      expect(q['code_challenge_method'], 'S256');
      expect(exchange['code'], 'c1');
      expect(exchange['code_challenge_method'], 'S256');
      expect((exchange['code_verifier'] as String).length, greaterThanOrEqualTo(43));
    });

    test('a mismatched state is refused', () async {
      expect(openRouterSignIn(client: client, openBrowser: browser((_) => {'code': 'c', 'state': 'evil'})),
          throwsA(isA<CoachError>()));
    });
  });

  test('models put free ones first', () async {
    final models = await openRouterModels('k',
        client: MockClient((req) async {
          expect(req.url.queryParameters['supported_parameters'], 'tools');
          return json(modelList);
        }));
    expect(models.map((m) => m.id), ['qwen/qwen-9:free', 'openai/gpt-x']);
    expect(models.first.free, isTrue);
  });

  group('client', () {
    final tool = CoachTool('get_profile', 'Profile', const {'type': 'object'}, (_) => {'ftp_w': 250});

    test('picks a free model and runs tools until it answers', () async {
      final bodies = <Map<String, Object?>>[];
      final c = OpenRouterClient('k', client: MockClient((req) async {
        if (req.url.path.endsWith('/models')) return json(modelList);
        expect(req.headers['authorization'], 'Bearer k');
        expect(req.headers['X-OpenRouter-Title'], 'Indoor Cycling');
        final b = jsonDecode(req.body) as Map<String, Object?>;
        bodies.add(b);
        return json(bodies.length == 1
            ? {
                'choices': [
                  {
                    'finish_reason': 'tool_calls',
                    'message': {
                      'role': 'assistant',
                      'content': null,
                      'tool_calls': [
                        {'id': 't1', 'type': 'function', 'function': {'name': 'get_profile', 'arguments': '{}'}}
                      ],
                    }
                  }
                ]
              }
            : {
                'choices': [
                  {'finish_reason': 'stop', 'message': {'role': 'assistant', 'content': 'FTP is 250 W.'}}
                ]
              });
      }));

      final convo = await c.reply([{'role': 'user', 'content': 'ftp?'}], system: 'sys', tools: [tool]);
      expect(bodies.first['model'], 'qwen/qwen-9:free');
      final sent = bodies[1]['messages'] as List;
      expect((sent.first as Map)['role'], 'system');
      expect((sent[3] as Map), {'role': 'tool', 'tool_call_id': 't1', 'content': '{"ftp_w":250}'});
      expect(((bodies.first['tools'] as List).single as Map)['function'], isA<Map>());
      expect(visibleText(convo.last), 'FTP is 250 W.');
      expect(visibleText(convo[2]), isNull); // the tool result stays hidden
      expect(visibleText(convo[1]), isNull); // the tool call too
    });

    test('free-model limits and errors sent with HTTP 200 are errors', () async {
      final limited = OpenRouterClient('k', model: 'm',
          client: MockClient((_) async => json({'error': {'code': 429, 'message': 'Rate limit exceeded'}}, 429)));
      expect(limited.reply([{'role': 'user', 'content': 'hi'}], system: 's', tools: const []),
          throwsA(isA<CoachError>().having((e) => e.message, 'message', contains('50 requests'))));

      final midway = OpenRouterClient('k', model: 'm',
          client: MockClient((_) async => json({
                'choices': [
                  {'finish_reason': 'error', 'error': {'code': 502, 'message': 'Provider died'}, 'message': {'content': ''}}
                ]
              })));
      expect(midway.reply([{'role': 'user', 'content': 'hi'}], system: 's', tools: const []),
          throwsA(isA<CoachError>().having((e) => e.message, 'message', contains('Provider died'))));
    });
  });
}
