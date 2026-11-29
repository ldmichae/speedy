// Native platforms read the folder directly; web has no filesystem here.
export 'workout_folder_stub.dart' if (dart.library.io) 'workout_folder_io.dart';
