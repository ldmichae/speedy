import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'compete_controller.dart';
import 'group_ride_controller.dart';
import 'recorder_controller.dart';

/// One colour per other rider, by slot (cycling past six).
const riderColors = [
  Color(0xFFDC2626),
  Color(0xFF16A34A),
  Color(0xFF9333EA),
  Color(0xFFEA580C),
  Color(0xFF0891B2),
  Color(0xFFDB2777),
];
Color riderColor(int slot) => riderColors[slot % riderColors.length];

/// Someone else on the course you are riding: a Compete ghost or a rider in
/// your group.
class CourseRider {
  const CourseRider(this.id, this.slot, this.name, this.meters, this.reading);

  /// Stays the same for as long as they are on the course.
  final String id;

  /// Theirs while they ride: their colour (and lane, in the World view)
  /// does not move when someone else comes or goes.
  final int slot;
  final String name;

  /// How far along the course they are.
  final double meters;

  /// Changes exactly when [meters] is a new reading. A group rider is heard
  /// once a second; between messages they have not stopped, there is just
  /// nothing new.
  final int reading;

  Color get color => riderColor(slot);
}

/// Everyone else on the course you are riding: the Compete ghosts you race
/// (slots in the order picked), then your group riders (after them, each in
/// the slot they were given on arrival).
final courseRidersProvider = Provider<List<CourseRider>>((ref) {
  final standings = ref.watch(raceStandingsProvider);
  final ghosts = ref.watch(competeProvider.select((r) => r?.rivals.length ?? 0));
  // A ghost is where its effort says at the race clock: a new reading
  // whenever the clock moves, so one waiting at the finish stops.
  final clock = standings.isEmpty
      ? 0
      : ref.watch(recorderProvider.select((r) => r.elapsed)).inMilliseconds;
  return [
    for (final (i, s) in standings.indexed)
      CourseRider('ghost:${s.ghost.id}', i, s.ghost.name, s.meters, clock),
    for (final MapEntry(key: id, value: r)
        in ref.watch(groupRidersHereProvider).entries)
      CourseRider('group:$id', ghosts + r.slot, r.name, r.meters,
          r.heardAt?.microsecondsSinceEpoch ?? 0),
  ];
});
