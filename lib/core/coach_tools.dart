import 'coach_client.dart';
import 'fitness_stats.dart';
import 'ride_record.dart';
import 'rider_profile.dart';
import 'training_load.dart';

/// What the coach is told about itself. Kept fixed so it stays cached.
const coachSystemPrompt = '''
You are the training coach inside an indoor cycling app. You help the rider understand their past rides and training.

Use the tools to look up rides, the rider's FTP and profile; never invent numbers. If data is missing (no FTP, no heart rate, no rides in a range), say so plainly. Power is in watts, distance in km, time in minutes unless you say otherwise.

You cannot yet create workouts or routes, change settings, or see a ride in progress. Keep answers short and practical. Write plain text, not Markdown: the app shows your reply as-is.''';

/// The read-only tools over the rider's saved rides.
List<CoachTool> rideTools({
  required List<RideRecord> rides,
  required int? ftp,
  required RiderProfile profile,
  required DateTime now,
}) {
  RideRecord byId(Object? id) => rides.firstWhere((r) => r.id == id,
      orElse: () => throw ArgumentError('No ride with id $id'));

  return [
    CoachTool(
      'get_profile',
      "Today's date, the rider's FTP (null if unset) and body profile.",
      const {'type': 'object', 'properties': {}},
      (_) => {
        'today': _date(now),
        'ftp_w': ftp,
        'weight_kg': profile.weightKg,
        'height_cm': profile.heightCm,
        'age': profile.age,
        'sex': profile.sex?.name,
        'saved_rides': rides.length,
      },
    ),
    CoachTool(
      'list_rides',
      'Saved rides, newest first, with headline numbers. Dates are local, YYYY-MM-DD, inclusive.',
      const {
        'type': 'object',
        'properties': {
          'from': {'type': 'string', 'description': 'Earliest date, YYYY-MM-DD'},
          'to': {'type': 'string', 'description': 'Latest date, YYYY-MM-DD'},
          'limit': {'type': 'integer', 'description': 'At most this many (default 20, max 100)'},
        },
      },
      (input) {
        final from = _parseDate(input['from']);
        final to = _parseDate(input['to']);
        final limit = ((input['limit'] as num?)?.toInt() ?? 20).clamp(1, 100);
        return [
          for (final r in rides)
            if ((from == null || !dayOf(r.startedAt).isBefore(from)) &&
                (to == null || !dayOf(r.startedAt).isAfter(to)))
              rideSummary(r, ftp),
        ].take(limit).toList();
      },
    ),
    CoachTool(
      'ride_detail',
      'One ride in depth: best efforts, time in power zones (needs FTP), heart rate and cadence.',
      const {
        'type': 'object',
        'properties': {
          'id': {'type': 'string', 'description': 'Ride id from list_rides'},
        },
        'required': ['id'],
      },
      (input) => rideDetail(byId(input['id']), ftp),
    ),
    CoachTool(
      'weekly_totals',
      'Totals per week (Monday start) for the last N weeks, oldest first: rides, hours, km, TSS (needs FTP).',
      const {
        'type': 'object',
        'properties': {
          'weeks': {'type': 'integer', 'description': 'How many weeks (default 8, max 52)'},
        },
      },
      (input) => weeklyTotals(
          rides, ftp, now, ((input['weeks'] as num?)?.toInt() ?? 8).clamp(1, 52)),
    ),
  ];
}

String _date(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DateTime? _parseDate(Object? v) {
  if (v == null) return null;
  final d = DateTime.tryParse('$v');
  if (d == null) throw ArgumentError('Bad date "$v", use YYYY-MM-DD');
  return dayOf(d);
}

double? _round(num? v, [int places = 0]) =>
    v == null ? null : double.parse(v.toStringAsFixed(places));

double? _avg(Iterable<num?> vs) {
  final xs = vs.whereType<num>().toList();
  return xs.isEmpty ? null : xs.reduce((a, b) => a + b) / xs.length;
}

/// Headline numbers for one ride.
Map<String, Object?> rideSummary(RideRecord r, int? ftp) {
  final s = r.stats;
  final perSec = powerPerSecond(r.samples);
  final np = normalizedPower(perSec);
  final kind = r.samples.any((x) => x.target != null)
      ? 'erg_workout'
      : r.samples.any((x) => x.grade != null)
          ? 'route'
          : 'free_ride';
  return {
    'id': r.id,
    'started': r.startedAt.toIso8601String(),
    'kind': kind,
    'minutes': _round(s.duration.inSeconds / 60, 1),
    'km': _round(s.distanceKm, 1),
    'avg_w': _round(s.avgPower),
    'np_w': _round(np),
    if (ftp != null && np != null) 'intensity_factor': _round(np / ftp, 2),
    if (ftp != null && np != null) 'tss': _round(tss(np, ftp, perSec.length)),
    'avg_hr': _round(_avg(r.samples.map((x) => x.heartRate))),
    'climb_m': _round(s.elevationGainMeters),
    'kcal': _round(s.kcal),
  };
}

/// [rideSummary] plus best efforts, zones, maxima and cadence.
Map<String, Object?> rideDetail(RideRecord r, int? ftp) {
  final perSec = powerPerSecond(r.samples);
  final hrs = r.samples.map((x) => x.heartRate).whereType<int>();
  return {
    ...rideSummary(r, ftp),
    'max_w': perSec.isEmpty ? null : perSec.reduce((a, b) => a > b ? a : b),
    'max_hr': hrs.isEmpty ? null : hrs.reduce((a, b) => a > b ? a : b),
    'avg_cadence': _round(_avg(r.samples.map((x) => x.cadence))),
    'best_avg_w': {
      for (final (label, secs) in const [('5s', 5), ('1min', 60), ('5min', 300), ('20min', 1200), ('60min', 3600)])
        label: _round(bestAverage(perSec, secs)),
    },
    if (ftp != null)
      'minutes_in_zone': {
        for (final (i, secs) in secondsInZones(perSec, ftp).indexed)
          'Z${i + 1}': _round(secs / 60, 1),
      },
    if (ftp != null) 'zone_upper_pct_ftp': zoneUpperPercent,
  };
}

/// Totals for the [weeks] weeks up to the one holding [now], oldest first.
List<Map<String, Object?>> weeklyTotals(
    List<RideRecord> rides, int? ftp, DateTime now, int weeks) {
  final today = dayOf(now);
  final thisMonday = DateTime(today.year, today.month, today.day - (today.weekday - 1));
  final out = <Map<String, Object?>>[];
  for (var w = weeks - 1; w >= 0; w--) {
    final start = DateTime(thisMonday.year, thisMonday.month, thisMonday.day - 7 * w);
    final end = DateTime(start.year, start.month, start.day + 7);
    final inWeek =
        rides.where((r) => !r.startedAt.isBefore(start) && r.startedAt.isBefore(end));
    var seconds = 0, km = 0.0, load = 0.0;
    for (final r in inWeek) {
      final s = r.stats;
      seconds += s.duration.inSeconds;
      km += s.distanceKm;
      final perSec = powerPerSecond(r.samples);
      final np = normalizedPower(perSec);
      if (ftp != null && np != null) load += tss(np, ftp, perSec.length);
    }
    out.add({
      'week_of': _date(start),
      'rides': inWeek.length,
      'hours': _round(seconds / 3600, 1),
      'km': _round(km, 1),
      if (ftp != null) 'tss': _round(load),
    });
  }
  return out;
}
