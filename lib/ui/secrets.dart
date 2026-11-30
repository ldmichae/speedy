import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where secrets live: the system keychain / credential store.
final secureStorageProvider =
    Provider<FlutterSecureStorage>((ref) => const FlutterSecureStorage());

/// Keychains fail on some setups (unsigned macOS builds, restored Android
/// backups). A failed read means "nothing saved"; the rider signs in again.
Future<String?> readSecret(Ref ref, String key) async {
  try {
    final v = await ref.read(secureStorageProvider).read(key: key);
    return (v == null || v.isEmpty) ? null : v;
  } catch (_) {
    return null;
  }
}

/// False if the keychain refused; the value then lasts until the app closes.
Future<bool> writeSecret(Ref ref, String key, String? value) async {
  try {
    final s = ref.read(secureStorageProvider);
    value == null ? await s.delete(key: key) : await s.write(key: key, value: value);
    return true;
  } catch (_) {
    return false;
  }
}
