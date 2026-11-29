import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_cycling/core/ride_recording.dart';
import 'package:indoor_cycling/core/training_load.dart';

void main() {
  test('power per second holds each sample until the next', () {
    final s = [
      const RideSample(t: 0, power: 100),
      const RideSample(t: 2.5, power: 200),
      const RideSample(t: 3, power: null),
      const RideSample(t: 4, power: 300),
    ];
    expect(powerPerSecond(s), [100, 100, 100, 0, 300]);
    expect(powerPerSecond(const []), isEmpty);
  });

  test('best average finds the strongest window', () {
    final p = [100, 100, 400, 400, 100];
    expect(bestAverage(p, 2), 400);
    expect(bestAverage(p, 5), 220);
    expect(bestAverage(p, 6), isNull);
  });

  test('steady power normalizes to itself; one hour at FTP is 100 TSS', () {
    final p = List.filled(3600, 250);
    expect(normalizedPower(p), closeTo(250, 1e-9));
    expect(tss(250, 250, 3600), closeTo(100, 1e-9));
    expect(normalizedPower(List.filled(29, 250)), isNull);
  });

  test('surges raise NP above the average', () {
    final p = [for (var i = 0; i < 600; i++) (i ~/ 60).isEven ? 100 : 300];
    expect(normalizedPower(p)!, greaterThan(200));
  });

  test('zones split on percent of FTP', () {
    // FTP 200: 100 W = 50 % (Z1), 110 W = 55 % (Z2), 400 W = 200 % (Z7)
    expect(secondsInZones([100, 110, 400, 400], 200), [1, 1, 0, 0, 0, 0, 2]);
  });
}
