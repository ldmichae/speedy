import 'dart:math' as math;

import 'ride_recording.dart';

/// Power for each whole second of moving time: each sample's watts hold until
/// the next sample. Missing power counts as 0 (coasting or a dropout).
List<int> powerPerSecond(List<RideSample> samples) {
  if (samples.isEmpty) return const [];
  final out = List<int>.filled(samples.last.t.floor() + 1, 0);
  var i = 0;
  for (var sec = 0; sec < out.length; sec++) {
    while (i + 1 < samples.length && samples[i + 1].t <= sec) {
      i++;
    }
    out[sec] = samples[i].power ?? 0;
  }
  return out;
}

/// Best average power over each window of [seconds]; null if the ride is
/// shorter than that.
double? bestAverage(List<int> perSecond, int seconds) {
  if (seconds <= 0 || perSecond.length < seconds) return null;
  var sum = 0;
  for (var i = 0; i < seconds; i++) {
    sum += perSecond[i];
  }
  var best = sum;
  for (var i = seconds; i < perSecond.length; i++) {
    sum += perSecond[i] - perSecond[i - seconds];
    if (sum > best) best = sum;
  }
  return best / seconds;
}

/// Normalized power: the 4th-power mean of 30 s rolling averages. Null for
/// rides under 30 s.
double? normalizedPower(List<int> perSecond) {
  if (perSecond.length < 30) return null;
  var sum = 0;
  for (var i = 0; i < 30; i++) {
    sum += perSecond[i];
  }
  var acc = 0.0;
  var n = 0;
  for (var i = 30; i <= perSecond.length; i++) {
    acc += math.pow(sum / 30, 4);
    n++;
    if (i < perSecond.length) sum += perSecond[i] - perSecond[i - 30];
  }
  return math.pow(acc / n, 0.25).toDouble();
}

/// Training stress score: one hour at FTP is 100.
double tss(double np, int ftp, int seconds) =>
    seconds * np * (np / ftp) / (ftp * 3600) * 100;

/// Upper bounds (percent of FTP, exclusive) of Coggan zones 1-6; zone 7 is
/// everything above.
const zoneUpperPercent = [55, 75, 90, 105, 120, 150];

/// Seconds spent in each of the 7 power zones.
List<int> secondsInZones(List<int> perSecond, int ftp) {
  final zones = List<int>.filled(7, 0);
  for (final w in perSecond) {
    final pct = w * 100 / ftp;
    var z = zoneUpperPercent.indexWhere((u) => pct < u);
    if (z == -1) z = 6;
    zones[z]++;
  }
  return zones;
}
