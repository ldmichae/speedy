import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../core/plan.dart';
import '../core/workout_import.dart';

/// Asks for a .zwo/.erg/.mrc file and parses it; null if cancelled. Problems
/// are shown in a snackbar.
Future<Plan?> pickWorkoutPlan(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final file = await FilePicker.pickFile(
        type: FileType.custom, allowedExtensions: ['zwo', 'erg', 'mrc']);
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
