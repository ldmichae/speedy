import 'package:xml/xml.dart';

import 'plan.dart';

/// File extensions [parseWorkout] reads.
const workoutExtensions = ['zwo', 'erg', 'mrc'];

/// Turns a workout file into a [Plan]: Zwift `.zwo` (percent of FTP), or
/// `.erg` (watts) / `.mrc` (percent). Throws [FormatException] if unusable.
Plan parseWorkout(String text, String fileName) {
  final ext = fileName.split('.').last.toLowerCase();
  final fallback = fileName.replaceAll(RegExp(r'\.[^.]*$'), '');
  final plan = ext == 'zwo' ? _zwo(text, fallback) : _ergMrc(text, fallback);
  final max = Plan.maxFor(plan.percent);
  final steps = plan.expand();
  if (steps.isEmpty) throw const FormatException('Workout has no steps.');
  if (steps.any((s) => s.from > max || s.to > max)) {
    throw FormatException('Workout goes above $max ${plan.percent ? '% FTP' : 'W'}.');
  }
  return plan;
}

Plan _zwo(String text, String fallback) {
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(text);
  } on XmlException catch (e) {
    throw FormatException('Not a valid workout file: ${e.message}');
  }
  final workout = doc.findAllElements('workout').firstOrNull;
  if (workout == null) throw const FormatException('No <workout> in that file.');
  double num(XmlElement e, String a, [double? or]) {
    final v = double.tryParse(e.getAttribute(a) ?? '') ?? or;
    if (v == null || v < 0) {
      throw FormatException('${e.name.local} has a bad or missing $a.');
    }
    return v;
  }

  int secs(XmlElement e, String a) {
    final s = num(e, a).round();
    if (s <= 0) throw FormatException('${e.name.local} has no duration.');
    return s;
  }

  int pct(double frac) => (frac * 100).round();
  final blocks = <PlanBlock>[];
  for (final e in workout.childElements) {
    switch (e.name.local) {
      case 'SteadyState':
        final p = num(e, e.getAttribute('Power') == null ? 'PowerLow' : 'Power');
        blocks.add(PlanBlock([PlanStep(secs(e, 'Duration'), pct(p))]));
      case 'Warmup' || 'Cooldown' || 'Ramp':
        // PowerLow is where it starts, even on a cooldown that falls.
        blocks.add(PlanBlock([
          PlanStep(secs(e, 'Duration'), pct(num(e, 'PowerLow')),
              pct(num(e, 'PowerHigh')))
        ]));
      case 'IntervalsT':
        final n = num(e, 'Repeat', 1).round();
        blocks.add(PlanBlock([
          PlanStep(secs(e, 'OnDuration'), pct(num(e, 'OnPower'))),
          PlanStep(secs(e, 'OffDuration'), pct(num(e, 'OffPower'))),
        ], repeat: n < 1 ? 1 : n));
      case 'FreeRide' || 'MaxEffort':
        // shortcut: ERG needs a target, so free/max sections ride at 50% FTP;
        // upgrade if plans gain a "no target" step.
        blocks.add(PlanBlock([PlanStep(secs(e, 'Duration'), 50)]));
      // Text events, cadence hints etc. carry no target: ignored.
    }
  }
  final name = doc.findAllElements('name').firstOrNull?.innerText.trim();
  return Plan(name == null || name.isEmpty ? fallback : name, blocks,
      percent: true);
}

Plan _ergMrc(String text, String fallback) {
  final header = RegExp(r'\[COURSE HEADER\]([\s\S]*?)\[END COURSE HEADER\]',
          caseSensitive: false)
      .firstMatch(text)
      ?.group(1);
  final data = RegExp(r'\[COURSE DATA\]([\s\S]*?)\[END COURSE DATA\]',
          caseSensitive: false)
      .firstMatch(text)
      ?.group(1);
  if (header == null || data == null) {
    throw const FormatException('Not a valid ERG or MRC file.');
  }
  final percent = RegExp(r'PERCENT', caseSensitive: false).hasMatch(header);
  String? field(String key) => RegExp('^\\s*$key\\s*=\\s*(.+)\$',
          caseSensitive: false, multiLine: true)
      .firstMatch(header)
      ?.group(1)
      ?.trim();
  final pts = <(double, double)>[];
  for (final line in data.split('\n')) {
    final cols = line.trim().split(RegExp(r'\s+'));
    if (cols.length < 2) continue;
    final t = double.tryParse(cols[0]), v = double.tryParse(cols[1]);
    if (t == null || v == null || v < 0 || (pts.isNotEmpty && t < pts.last.$1)) {
      throw FormatException('Bad course data line: ${line.trim()}');
    }
    pts.add((t, v));
  }
  // Each pair of points is a segment: flat when values match, else a ramp.
  final blocks = <PlanBlock>[];
  for (var i = 1; i < pts.length; i++) {
    final s = ((pts[i].$1 - pts[i - 1].$1) * 60).round();
    if (s <= 0) continue; // a vertical jump between segments
    blocks.add(PlanBlock(
        [PlanStep(s, pts[i - 1].$2.round(), pts[i].$2.round())]));
  }
  final name = field('DESCRIPTION') ?? field('FILE NAME');
  return Plan(name == null || name.isEmpty ? fallback : name, blocks,
      percent: percent);
}
