import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:indoor_cycling/core/chatgpt_auth.dart';
import 'package:indoor_cycling/core/coach_client.dart';
import 'package:indoor_cycling/core/openai_client.dart';
import 'package:indoor_cycling/ui/coach_screen.dart';

String jwt(Map<String, Object?> claims) =>
    'h.${base64Url.encode(utf8.encode(jsonEncode(claims))).replaceAll('=', '')}.sig';

final now = DateTime(2026, 11, 29, 12);
int secs(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

void main() {
  test('host ids are v4 UUID URNs', () {
    expect(newHostId(),
        matches(RegExp(r'^urn:uuid:[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
  });

  group('sign in', () {
    late Uri authorizeUrl;
    late Map<String, String> tokenForm;
    String scope = 'openid profile email offline_access resource.invoke chatgpt.tokens.use.direct';

    ChatGptAuth auth({String? issuedOnToken}) => ChatGptAuth(
          now: () => now,
          client: MockClient((req) async {
            tokenForm = Uri.splitQueryString(req.body);
            final nonce = authorizeUrl.queryParameters['nonce'];
            return http.Response(
                jsonEncode({
                  'access_token': jwt({'scope': scope}),
                  'refresh_token': 'r1',
                  'id_token': jwt({
                    'iss': 'https://auth.openai.com',
                    'aud': 'oaiapp_1',
                    'sub': 'user-1',
                    'email': 'rider@example.com',
                    if (nonce != null) 'nonce': nonce,
                    'exp': secs(now) + 3600,
                  }),
                  'expires_in': 3600,
                  'scope': scope,
                }),
                200);
          }),
        );

    Future<Map<String, String>> Function(Uri Function(Uri)) browser(
            Map<String, String> Function(Map<String, String> q) reply) =>
        (url) async {
          authorizeUrl = url(Uri.parse('http://127.0.0.1:5555/auth/callback'));
          return reply(authorizeUrl.queryParameters);
        };

    test('first sign-in registers dynamically and keeps the issued client id', () async {
      final s = await auth().signIn(
        hostId: 'urn:uuid:x',
        openBrowser: browser((q) => {'code': 'c1', 'state': q['state']!, 'client_id': 'oaiapp_1'}),
      );
      final q = authorizeUrl.queryParameters;
      expect(q['client_id'], 'dynamic_agent_client');
      expect(q['agent_name_hint'], 'Indoor Cycling');
      expect(q['ext_agent_host_id'], 'urn:uuid:x');
      expect(q['code_challenge_method'], 'S256');
      expect(q['scope'], contains('chatgpt.tokens.use.direct'));
      expect(q['resource'], 'https://api.openai.com/v1');
      expect(q.containsKey('id_token_hint'), isFalse);

      expect(tokenForm['client_id'], 'oaiapp_1');
      expect(tokenForm['grant_type'], 'authorization_code');
      expect(tokenForm['redirect_uri'], 'http://127.0.0.1:5555/auth/callback');
      expect(tokenForm['code_verifier']!.length, inInclusiveRange(43, 128));

      expect(s.clientId, 'oaiapp_1');
      expect(s.email, 'rider@example.com');
      expect(s.planUsage, isTrue);
      expect(ChatGptSession.fromJson(jsonDecode(jsonEncode(s.toJson())))!.refreshToken, 'r1');
    });

    test('reauthorization reuses the client id and hints the account', () async {
      final first = await auth().signIn(
        hostId: 'h',
        openBrowser: browser((q) => {'code': 'c', 'state': q['state']!, 'client_id': 'oaiapp_1'}),
      );
      await auth().signIn(
        hostId: 'h',
        clientId: 'oaiapp_1',
        previous: first,
        openBrowser: browser((q) => {'code': 'c', 'state': q['state']!}),
      );
      final q = authorizeUrl.queryParameters;
      expect(q['client_id'], 'oaiapp_1');
      expect(q.containsKey('agent_name_hint'), isFalse);
      expect(q['id_token_hint'], first.idToken);
      expect(q['login_hint'], 'rider@example.com');
    });

    test('a mismatched state, a decline or a missing registration fails', () async {
      expect(auth().signIn(hostId: 'h', openBrowser: browser((q) => {'code': 'c', 'state': 'evil', 'client_id': 'oaiapp_1'})),
          throwsA(isA<ChatGptAuthError>()));
      expect(auth().signIn(hostId: 'h', openBrowser: browser((q) => {'error': 'access_denied', 'state': q['state']!})),
          throwsA(isA<ChatGptAuthError>()));
      expect(auth().signIn(hostId: 'h', openBrowser: browser((q) => {'code': 'c', 'state': q['state']!})),
          throwsA(isA<ChatGptAuthError>()));
    });

    test('signing in without plan usage is kept but marked', () async {
      scope = 'openid profile email offline_access';
      final s = await auth().signIn(
        hostId: 'h',
        openBrowser: browser((q) => {'code': 'c', 'state': q['state']!, 'client_id': 'oaiapp_1'}),
      );
      expect(s.planUsage, isFalse);
      scope = 'openid profile email offline_access resource.invoke chatgpt.tokens.use.direct';
    });
  });

  test('a dead refresh token asks the rider to sign in again', () async {
    final a = ChatGptAuth(client: MockClient((_) async => http.Response('{"error":"refresh_token_reused"}', 400)));
    final s = ChatGptSession(
        clientId: 'oaiapp_1', subject: 'u', idToken: 'x', accessToken: 'a', refreshToken: 'r',
        expiresAt: now, planUsage: true);
    expect(a.refresh(s), throwsA(isA<ChatGptAuthError>().having((e) => e.signInAgain, 'signInAgain', isTrue)));
  });

  group('responses client', () {
    String sse(List<Map<String, Object?>> events) =>
        events.map((e) => 'event: ${e['type']}\ndata: ${jsonEncode(e)}\n\n').join();

    final tool = CoachTool('get_profile', 'Profile', const {'type': 'object'}, (_) => {'ftp_w': 250});

    test('runs tools across streamed turns and resends history without ids', () async {
      final bodies = <Map<String, Object?>>[];
      final client = OpenAiClient(() async => 'tok', client: MockClient.streaming((req, body) async {
        if (req.url.path.endsWith('/models')) {
          return http.StreamedResponse(
              Stream.value(utf8.encode(jsonEncode({
                'models': [
                  {'slug': 'hidden', 'visibility': 'hide'},
                  {'slug': 'gpt-x', 'visibility': 'list'},
                ]
              }))),
              200);
        }
        final b = jsonDecode(await body.bytesToString()) as Map<String, Object?>;
        bodies.add(b);
        expect(req.headers['authorization'], 'Bearer tok');
        final events = bodies.length == 1
            ? [
                {'type': 'response.output_item.done', 'item': {'id': 'rs_1', 'type': 'reasoning', 'encrypted_content': 'enc'}},
                {
                  'type': 'response.output_item.done',
                  'item': {'id': 'fc_1', 'type': 'function_call', 'call_id': 'call_1', 'namespace': 'rides', 'name': 'get_profile', 'arguments': '{}'}
                },
                {'type': 'response.completed', 'response': {}},
              ]
            : [
                {'type': 'response.output_text.delta', 'delta': 'Your FTP'},
                {
                  'type': 'response.output_item.done',
                  'item': {
                    'id': 'msg_1', 'type': 'message', 'role': 'assistant',
                    'content': [{'type': 'output_text', 'text': 'Your FTP is 250 W.'}]
                  }
                },
                {'type': 'response.completed', 'response': {}},
              ];
        return http.StreamedResponse(Stream.value(utf8.encode(sse(events))), 200);
      }));

      final convo = await client.reply([{'role': 'user', 'content': 'ftp?'}], system: 'sys', tools: [tool]);

      expect(bodies.first['model'], 'gpt-x');
      expect(bodies.first['store'], false);
      expect(bodies.first['stream'], true);
      expect(bodies.first['instructions'], 'sys');
      expect(((bodies.first['tools'] as List).single as Map)['type'], 'namespace');
      final resent = bodies[1]['input'] as List;
      expect(resent.map((i) => (i as Map)['type']), [null, 'reasoning', 'function_call', 'function_call_output']);
      expect(resent.every((i) => !(i as Map).containsKey('id')), isTrue);
      expect((resent[3] as Map)['output'], '{"ftp_w":250}');
      expect((resent[3] as Map)['call_id'], 'call_1');
      expect(visibleText(convo.last), 'Your FTP is 250 W.');
      expect(visibleText(convo[1]), isNull); // reasoning stays hidden
    });

    OpenAiClient failing(String stream, [int status = 200]) =>
        OpenAiClient(() async => 'tok', client: MockClient.streaming((req, _) async {
          if (req.url.path.endsWith('/models')) {
            return http.StreamedResponse(
                Stream.value(utf8.encode('{"models":[{"slug":"m","visibility":"list"}]}')), 200);
          }
          return http.StreamedResponse(Stream.value(utf8.encode(stream)), status);
        }));

    test('a usage limit mid-stream offers the usage page', () async {
      final c = failing(sse([
        {'type': 'response.failed', 'response': {'error': {'code': 'subscription_sharing_usage_limit_exceeded'}}}
      ]));
      expect(c.reply([{'role': 'user', 'content': 'hi'}], system: 's', tools: const []),
          throwsA(isA<CoachError>().having((e) => e.usageLimit, 'usageLimit', isTrue)));
    });

    test('a stream that ends without completing is an error', () async {
      final c = failing(sse([{'type': 'response.output_text.delta', 'delta': 'Hal'}]));
      expect(c.reply([{'role': 'user', 'content': 'hi'}], system: 's', tools: const []), throwsA(isA<CoachError>()));
    });

    test('admission errors with a detail body are readable', () async {
      final c = failing('{"detail":"Region not supported"}', 403);
      expect(c.reply([{'role': 'user', 'content': 'hi'}], system: 's', tools: const []),
          throwsA(isA<CoachError>().having((e) => e.message, 'message', contains('Region not supported'))));
    });
  });
}
