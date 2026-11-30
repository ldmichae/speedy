import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:indoor_cycling/core/strava.dart';

final config = StravaConfig('42', Uri.parse('https://tok.example/'));

const tokens = {
  'access_token': 'acc',
  'refresh_token': 'ref',
  'expires_at': 1900000000,
  'athlete': {'id': 7, 'firstname': 'Ada', 'lastname': 'L'},
};

/// Plays the browser: answers the authorize URL with [reply], adding the
/// state it was sent unless [state] overrides it.
Future<Map<String, String>> Function(Uri Function(Uri)) browser(Map<String, String> reply,
        {String? state, void Function(Uri)? saw}) =>
    (url) async {
      final u = url(Uri.parse('http://localhost:5555/'));
      saw?.call(u);
      return {'state': state ?? u.queryParameters['state']!, ...reply};
    };

void main() {
  group('sign-in', () {
    test('exchanges the code through the token server, never with a secret', () async {
      late http.Request sent;
      Uri? authorize;
      final s = Strava(config, client: MockClient((req) async {
        sent = req;
        return http.Response(jsonEncode(tokens), 200);
      }));
      final session = await s.signIn(browser(
          {'code': 'c0de', 'scope': 'read,activity:write,read_all'},
          saw: (u) => authorize = u));

      expect(authorize!.queryParameters['client_id'], '42');
      expect(authorize!.queryParameters['scope'], 'read,read_all,activity:write');
      expect(sent.url.toString(), 'https://tok.example/token');
      expect(jsonDecode(sent.body), {'code': 'c0de'});
      expect(session.athleteId, 7);
      expect(session.athleteName, 'Ada L');
      expect(StravaSession.fromJson(jsonDecode(jsonEncode(session.toJson())))!.refreshToken, 'ref');
    });

    test('refuses a reply with the wrong state, or missing permissions', () async {
      final s = Strava(config, client: MockClient((_) async => fail('no token call')));
      await expectLater(s.signIn(browser({'code': 'c'}, state: 'other')), throwsA(isA<StravaError>()));
      await expectLater(
          s.signIn(browser({'code': 'c', 'scope': 'read,read_all'})),
          throwsA(isA<StravaError>().having((e) => e.message, 'message', contains('Upload'))));
      await expectLater(s.signIn(browser({'error': 'access_denied'})), throwsA(isA<StravaError>()));
    });

    test('a refused refresh means connect again', () async {
      final s = Strava(config, client: MockClient((_) async => http.Response('{"message":"Bad Request"}', 400)));
      final old = StravaSession(athleteId: 7, accessToken: 'a', refreshToken: 'r', expiresAt: DateTime(2020));
      await expectLater(s.refresh(old),
          throwsA(isA<StravaError>().having((e) => e.signInAgain, 'signInAgain', true)));
    });
  });

  test('upload waits for Strava to make the activity', () async {
    var polls = 0;
    final s = Strava(config, pollEvery: Duration.zero, client: MockClient((req) async {
      expect(req.headers['Authorization'], 'Bearer tok');
      if (req.method == 'POST') {
        expect(req.url.path, '/api/v3/uploads');
        expect(utf8.decode(req.bodyBytes, allowMalformed: true), contains('name="data_type"\r\n\r\nfit'));
        return http.Response('{"id_str":"99","activity_id":null,"error":null}', 201);
      }
      expect(req.url.path, '/api/v3/uploads/99');
      return http.Response(++polls < 2 ? '{"id_str":"99"}' : '{"id_str":"99","activity_id":1234}', 200);
    }));
    expect(await s.uploadFit('tok', Uint8List(4), name: 'Ride', externalId: 'x'), 1234);
  });

  test('upload reports a duplicate', () async {
    final s = Strava(config, client: MockClient((_) async =>
        http.Response('{"id_str":"9","error":"x.fit duplicate of activity 5"}', 201)));
    await expectLater(s.uploadFit('tok', Uint8List(4), name: 'R', externalId: 'x'),
        throwsA(isA<StravaError>().having((e) => e.message, 'message', contains('duplicate'))));
  });

  test('routes are listed, then downloaded as GPX', () async {
    final s = Strava(config, client: MockClient((req) async {
      if (req.url.path == '/api/v3/athletes/7/routes') {
        return http.Response(jsonEncode([
          {'id': 1, 'id_str': '3344556677889900112', 'name': 'Hill loop', 'distance': 12345.0},
        ]), 200);
      }
      expect(req.url.path, '/api/v3/routes/3344556677889900112/export_gpx');
      return http.Response(
          '<gpx><trk><trkseg><trkpt lat="45" lon="7"/><trkpt lat="45.01" lon="7"/></trkseg></trk></gpx>', 200);
    }));
    final list = await s.routes('tok', 7);
    expect(list.single.name, 'Hill loop');
    expect(list.single.distanceMeters, 12345);
    final r = await s.route('tok', list.single);
    expect(r.name, 'Hill loop');
  });

  test('a 401 means the connection was revoked', () async {
    final s = Strava(config, client: MockClient((_) async => http.Response('{}', 401)));
    await expectLater(s.routes('tok', 7),
        throwsA(isA<StravaError>().having((e) => e.signInAgain, 'signInAgain', true)));
  });
}
