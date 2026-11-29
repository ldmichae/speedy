import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_cycling/core/workout_folder.dart';

void main() {
  test('reads workout files in a folder and its subfolders, nothing else',
      () async {
    final dir = await Directory.systemTemp.createTemp('workouts');
    addTearDown(() => dir.delete(recursive: true));
    await File('${dir.path}/b.ERG').writeAsString('erg');
    await File('${dir.path}/notes.txt').writeAsString('no');
    await Directory('${dir.path}/sub').create();
    await File('${dir.path}/sub/a.zwo').writeAsString('zwo');

    final files = await readWorkoutFolder(dir.path);

    expect(files, [('b.ERG', 'erg'), ('a.zwo', 'zwo')]);
  });
}
