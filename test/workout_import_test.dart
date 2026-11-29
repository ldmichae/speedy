import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_cycling/core/workout_import.dart';

void main() {
  test('zwo: ramps, steady, intervals; text events ignored', () {
    final p = parseWorkout('''
<workout_file><name>Over-unders</name><workout>
  <Warmup Duration="600" PowerLow="0.4" PowerHigh="0.75"/>
  <SteadyState Duration="300" Power="0.885"><textevent message="hi"/></SteadyState>
  <IntervalsT Repeat="3" OnDuration="60" OffDuration="30" OnPower="1.2" OffPower="0.5"/>
  <Cooldown Duration="300" PowerLow="0.7" PowerHigh="0.3"/>
  <FreeRide Duration="120"/>
</workout></workout_file>''', 'x.zwo');
    expect(p.name, 'Over-unders');
    expect(p.percent, isTrue);
    expect(p.blocks[2].repeat, 3);
    expect([for (final s in p.expand()) (s.seconds, s.from, s.to)], [
      (600, 40, 75), (300, 89, 89),
      (60, 120, 120), (30, 50, 50), (60, 120, 120), (30, 50, 50),
      (60, 120, 120), (30, 50, 50),
      (300, 70, 30), (120, 50, 50),
    ]);
  });

  test('erg: watts, jumps and ramps; name from header', () {
    final p = parseWorkout('''
[COURSE HEADER]
VERSION = 2
UNITS = ENGLISH
DESCRIPTION = Sweet spot
MINUTES WATTS
[END COURSE HEADER]
[COURSE DATA]
0.00	100
5.00	100
5.00	200
10.00	250
[END COURSE DATA]
''', 'ss.erg');
    expect(p.name, 'Sweet spot');
    expect(p.percent, isFalse);
    expect([for (final s in p.expand()) (s.seconds, s.from, s.to)],
        [(300, 100, 100), (300, 200, 250)]);
  });

  test('mrc is percent; name falls back to file name', () {
    final p = parseWorkout(
        '[COURSE HEADER]\nMINUTES PERCENT\n[END COURSE HEADER]\n'
        '[COURSE DATA]\n0 50\n1 50\n[END COURSE DATA]',
        'easy.mrc');
    expect((p.name, p.percent, p.totalSeconds), ('easy', true, 60));
  });

  test('rejects junk, empty and absurd workouts', () {
    for (final (text, name) in [
      ('not xml', 'a.zwo'),
      ('<workout_file><workout/></workout_file>', 'a.zwo'),
      ('<workout_file><workout><SteadyState Power="1"/></workout></workout_file>', 'a.zwo'),
      ('<workout_file><workout><SteadyState Duration="60" Power="9"/></workout></workout_file>', 'a.zwo'),
      ('hello', 'a.erg'),
      ('[COURSE HEADER]\n[END COURSE HEADER]\n[COURSE DATA]\n0 x\n[END COURSE DATA]', 'a.erg'),
    ]) {
      expect(() => parseWorkout(text, name), throwsFormatException, reason: text);
    }
  });
}
