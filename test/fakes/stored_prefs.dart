import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:indoor_cycling/core/prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stores [values] and hands the loaded preferences in, as main does.
Future<Override> storedPrefs([Map<String, Object> values = const {}]) async {
  SharedPreferences.setMockInitialValues(values);
  return prefsProvider.overrideWithValue(await SharedPreferences.getInstance());
}
