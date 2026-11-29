import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:indoor_cycling/core/coach_client.dart';
import 'package:indoor_cycling/core/coach_tools.dart';
import 'package:indoor_cycling/core/ride_record.dart';
import 'package:indoor_cycling/core/ride_recording.dart';
import 'package:indoor_cycling/core/rider_profile.dart';
import 'package:indoor_cycling/ui/coach_screen.dart';

RideRecord ride(DateTime at, int watts, {int seconds = 3600}) => RideRecord(
      startedAt: at,
      samples: [
        for (var t = 0; t <= seconds; t++)
          RideSample(t: t.toDouble(), power: watts, speed: 30, heartRate: 140, cadence: 90),
      ],
    );

http.Response json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

void main() {
  group('client', () {
    final echo = CoachTool('echo', 'Echoes', const {'type': 'object'}, (i) => {'got': i['x']});
    final ask = [
      {'role': 'user', 'content': 'hi'}
    ];

    test('runs tools until Claude answers, keeping every turn', () async {
      final sent = <Map<String, Object?>>[];
      final client = CoachClient('k', client: MockClient((req) async {
        final body = jsonDecode(req.body) as Map<String, Object?>;
        sent.add(body);
        expect(req.headers['x-api-key'], 'k');
        expect(body.containsKey('temperature'), isFalse);
        return sent.length == 1
            ? json({
                'stop_reason': 'tool_use',
                'content': [
                  {'type': 'thinking', 'thinking': '', 'signature': 'sig'},
                  {'type': 'tool_use', 'id': 't1', 'name': 'echo', 'input': {'x': 5}},
                  {'type': 'tool_use', 'id': 't2', 'name': 'nope', 'input': {}},
                ],
              })
            : json({
                'stop_reason': 'end_turn',
                'content': [
                  {'type': 'text', 'text': 'Done'}
                ],
              });
      }));

      final convo = await client.reply(ask, system: 's', tools: [echo]);
      expect(convo, hasLength(4));
      // Both results in one user message; the unknown tool is an error, not a crash.
      final results = (convo[2]['content'] as List).cast<Map<String, Object?>>();
      expect(results.map((r) => r['tool_use_id']), ['t1', 't2']);
      expect(results[0]['content'], '{"got":5}');
      expect(results[1]['is_error'], isTrue);
      // The thinking block went back unchanged.
      expect(((sent[1]['messages'] as List)[1] as Map)['content'],
          (convo[1]['content'] as List));
      expect(visibleText(convo.last), 'Done');
      expect(visibleText(convo[2]), isNull);
    });

    test('a rejected key is a readable error', () async {
      final client = CoachClient('bad', client: MockClient((_) async =>
          json({'type': 'error', 'error': {'type': 'authentication_error', 'message': 'invalid x-api-key'}}, 401)));
      expect(client.reply(ask, system: 's', tools: const []),
          throwsA(isA<CoachError>().having((e) => e.message, 'message', contains('rejected'))));
    });

    test('a refusal is an error, not an empty answer', () async {
      final client = CoachClient('k',
          client: MockClient((_) async => json({'stop_reason': 'refusal', 'content': []})));
      expect(client.reply(ask, system: 's', tools: const []), throwsA(isA<CoachError>()));
    });
  });

  group('tools', () {
    final now = DateTime(2026, 11, 29, 12); // a Sunday
    final rides = [
      ride(DateTime(2026, 11, 28, 9), 250),
      ride(DateTime(2026, 11, 20, 9), 200, seconds: 1800),
      ride(DateTime(2026, 10, 1, 9), 150),
    ];
    Object? call(String name, Map<String, Object?> input, {int? ftp = 250}) =>
        rideTools(rides: rides, ftp: ftp, profile: const RiderProfile(), now: now)
            .firstWhere((t) => t.name == name)
            .run(input);

    test('list_rides filters by date and reports load', () {
      final list = call('list_rides', {'from': '2026-11-01'}) as List;
      expect(list, hasLength(2));
      final first = list.first as Map;
      expect(first['np_w'], 250);
      expect(first['tss'], 100);
      expect(first['kind'], 'free_ride');
      expect(() => call('list_rides', {'from': 'last week'}), throwsArgumentError);
    });

    test('without FTP, load fields are left out rather than guessed', () {
      final r = (call('list_rides', {}, ftp: null) as List).first as Map;
      expect(r.containsKey('tss'), isFalse);
      expect((call('ride_detail', {'id': rides.first.id}, ftp: null) as Map)
          .containsKey('minutes_in_zone'), isFalse);
    });

    test('ride_detail has best efforts and zones', () {
      final d = call('ride_detail', {'id': rides.first.id}) as Map;
      expect((d['best_avg_w'] as Map)['20min'], 250);
      expect((d['minutes_in_zone'] as Map)['Z4'], closeTo(60, 0.1)); // 100 % FTP
      expect(() => call('ride_detail', {'id': 'x'}), throwsArgumentError);
    });

    test('weekly_totals groups by Monday weeks', () {
      final w = call('weekly_totals', {'weeks': 2}) as List;
      expect(w.map((e) => (e as Map)['week_of']), ['2026-11-16', '2026-11-23']);
      expect((w[0] as Map)['rides'], 1);
      expect((w[1] as Map)['hours'], 1.0);
    });
  });
}
