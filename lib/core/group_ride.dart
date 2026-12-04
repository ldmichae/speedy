import 'dart:convert';
import 'dart:math';

import 'route.dart';

/// Group rides: riders who share a group code wait together, start
/// together, and see each other on the group's route. The protocol is
/// described in worker/group-ride/src/index.js.
///
/// The code is the only key to the room, so it is random and hard to guess;
/// no 0/O or 1/I, so it reads out loud cleanly.
const _alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

/// How many riders a group may have, you included.
const groupSizes = (min: 2, max: 8);

String newGroupCode([Random? random]) {
  final r = random ?? Random.secure();
  return List.generate(6, (_) => _alphabet[r.nextInt(_alphabet.length)]).join();
}

/// The host's secret for the room, so a dropped host comes back as host.
String newHostKey([Random? random]) {
  final r = random ?? Random.secure();
  return List.generate(24, (_) => _alphabet[r.nextInt(_alphabet.length)]).join();
}

/// What the rider typed as a code, tidied; null if it is not one.
String? parseGroupCode(String typed) {
  final c = typed.trim().toUpperCase();
  return RegExp(r'^[A-Z0-9]{6}$').hasMatch(c) ? c : null;
}

/// Which course a rider is on, so only riders on yours are drawn. Kept short:
/// the room drops long messages.
String courseKey(RideCourse c) {
  final name = c.name.length > 80 ? c.name.substring(0, 80) : c.name;
  return '$name|${c.lengthMeters.round()}';
}

/// Another rider in the group, as they last said.
class GroupRider {
  const GroupRider(this.name,
      {this.course, this.meters = 0, this.watts, this.slot = 0, this.heardAt});
  final String name;

  /// Theirs for as long as they are in the group (the lowest free one when
  /// they arrived), so their colour does not move when others come and go.
  final int slot;

  /// When this was heard.
  final DateTime? heardAt;

  GroupRider heard(int slot, DateTime at) => GroupRider(name,
      course: course, meters: meters, watts: watts, slot: slot, heardAt: at);

  /// Their [courseKey]; null while they are not riding a route (waiting
  /// for the start, say).
  final String? course;

  /// How far along [course] they are.
  final double meters;
  final int? watts;
}

/// Your update, for the room to pass on: your name, and where you are if
/// you are riding a route.
String groupUpdate(String name,
        {String? course, double meters = 0, int? watts}) =>
    jsonEncode({
      'n': name,
      if (course != null) ...{'c': course, 'm': (meters * 10).round() / 10},
      if (watts != null) 'w': watts,
    });

/// The group's route, as the host publishes it to the room. The room only
/// recognises a message that starts with the "route" key.
String groupRouteMessage(SavedRoute r) => jsonEncode({'route': r.toJson()});

/// The host's word to start the ride; the room sends it to everyone.
const groupStartMessage = '{"start":true}';

/// The group as the room first tells a joiner: its route, how many riders
/// it is for, and whether the ride has started. Null if [text] is not that,
/// or the route is unusable.
({SavedRoute route, int max, bool started})? readGroupRoute(Object? text) {
  if (text is! String || !text.startsWith('{"route"')) return null;
  try {
    final j = jsonDecode(text) as Map;
    final route = SavedRoute.fromJson(j['route']), max = j['max'];
    if (route == null || max is! int) return null;
    return (route: route, max: max, started: j['started'] == true);
  } catch (_) {
    return null;
  }
}

/// One update from the room: rider [id] is at [rider], or (null) has left.
/// Null if it cannot be read; other riders' apps are not trusted.
({String id, GroupRider? rider})? readGroupMessage(Object? text) {
  if (text is! String) return null;
  Object? j;
  try {
    j = jsonDecode(text);
  } on FormatException {
    return null;
  }
  if (j is! Map || j['id'] is! String) return null;
  final id = j['id'] as String;
  if (j['left'] == true) return (id: id, rider: null);
  final (n, c, m, w) = (j['n'], j['c'], j['m'], j['w']);
  if (n is! String) return null;
  final riding = c is String && m is num && m.isFinite && m >= 0;
  if (c != null && !riding) return null;
  final name = n.trim().isEmpty ? 'Rider' : n.trim();
  return (
    id: id,
    rider: GroupRider(
      name.length > 24 ? name.substring(0, 24) : name,
      course: riding ? c : null,
      meters: riding ? m.toDouble() : 0,
      watts: w is int && w >= 0 && w < 3000 ? w : null,
    ),
  );
}
