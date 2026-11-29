import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Null if storage is unavailable; preferences are a convenience, never fatal.
Future<SharedPreferences?> prefs() async {
  try {
    return await SharedPreferences.getInstance();
  } catch (_) {
    return null;
  }
}

/// The preferences, loaded once before the app starts (see main) so every
/// setting has its stored value from the first read. Null where storage is
/// unavailable, and in tests that do not hand one in: settings then keep
/// their defaults and are not written.
final prefsProvider = Provider<SharedPreferences?>((ref) => null);

/// A notifier whose state survives restarts: the stored value from the
/// start (or [defaults]), and every [put] written.
abstract class PersistedNotifier<T> extends Notifier<T> {
  T get defaults;

  /// The stored value, or null if there is none or it is unusable.
  T? read(SharedPreferences p);

  Future<void> write(SharedPreferences p, T value);

  @override
  T build() {
    final p = ref.watch(prefsProvider);
    return (p == null ? null : read(p)) ?? defaults;
  }

  void put(T value) {
    state = value;
    final p = ref.read(prefsProvider);
    if (p != null) write(p, value).catchError((_) {}); // a convenience
  }
}
