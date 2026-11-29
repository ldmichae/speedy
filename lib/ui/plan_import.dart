import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../core/plan.dart';
import '../core/workout_folder.dart';
import '../core/workout_import.dart';

/// Asks for a .zwo/.erg/.mrc file and parses it; null if cancelled. Problems
/// are shown in a snackbar.
Future<Plan?> pickWorkoutPlan(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final file = await FilePicker.pickFile(
        type: FileType.custom, allowedExtensions: workoutExtensions);
    if (file == null) return null;
    final text = utf8.decode(await file.readAsBytes(), allowMalformed: true);
    return parseWorkout(text, file.name);
  } on FormatException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
  } catch (_) {
    messenger
        .showSnackBar(const SnackBar(content: Text('Could not import that file.')));
  }
  return null;
}

/// Asks for a folder and parses every workout file in it (subfolders too).
/// Files that do not parse are skipped; a snackbar gives the counts.
Future<List<Plan>> pickWorkoutFolder(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final dir = await FilePicker.getDirectoryPath(dialogTitle: 'Import workouts');
    if (dir == null) return const [];
    final plans = <Plan>[];
    var skipped = 0;
    for (final (name, text) in await readWorkoutFolder(dir)) {
      try {
        plans.add(parseWorkout(text, name));
      } on FormatException {
        skipped++;
      }
    }
    messenger.showSnackBar(SnackBar(
        content: Text('Imported ${plans.length} workout'
            '${plans.length == 1 ? '' : 's'}'
            '${skipped == 0 ? '' : '; skipped $skipped that could not be read'}.')));
    return plans;
  } catch (_) {
    messenger.showSnackBar(
        const SnackBar(content: Text('Could not read that folder.')));
    return const [];
  }
}
