import 'dart:convert';
import 'dart:io';

import 'workout_import.dart';

/// Workout files under [path], subfolders included, as (file name, text),
/// sorted by path so a set imports in a predictable order.
Future<List<(String, String)>> readWorkoutFolder(String path) async {
  final files = <File>[];
  await for (final e in Directory(path).list(recursive: true, followLinks: false)) {
    final ext = e.uri.pathSegments.last.split('.').last.toLowerCase();
    if (e is File && workoutExtensions.contains(ext)) files.add(e);
  }
  files.sort((a, b) => a.path.compareTo(b.path));
  return [
    for (final f in files)
      (
        f.uri.pathSegments.last,
        utf8.decode(await f.readAsBytes(), allowMalformed: true),
      ),
  ];
}
