import 'dart:typed_data';

import 'terrain_cache_stub.dart' if (dart.library.io) 'terrain_cache_io.dart'
    as impl;

/// Where downloaded terrain tiles (and the World view's land cover) are kept
/// so each is fetched once, ever.
abstract class TerrainCache {
  Future<Uint8List?> read(String key);

  /// Keeps [bytes] whole or not at all: a write cut short leaves no entry.
  Future<void> write(String key, Uint8List bytes);
}

extension KeptFetch on TerrainCache {
  /// What [check] makes of the bytes kept under [key], else of bytes from
  /// [fetch], which are kept once they pass. A kept entry that fails its
  /// check (a damaged file) is fetched again and replaced, so it repairs
  /// itself. Throws if [fetch] or the check of fresh bytes fails; nothing
  /// unchecked is ever kept.
  Future<T> fetchChecked<T>(String key,
      {required Future<Uint8List> Function() fetch,
      required Future<T> Function(Uint8List bytes) check}) async {
    final kept = await read(key);
    if (kept != null) {
      try {
        return await check(kept);
      } catch (_) {
        // Damaged: fetched again below.
      }
    }
    final bytes = await fetch();
    final value = await check(bytes);
    await write(key, bytes);
    return value;
  }
}

/// Disk on native platforms, in [folder] with files ending [extension];
/// memory only on web (which does not use tiles).
TerrainCache createTerrainCache(
        {String folder = 'terrain', String extension = 'png'}) =>
    impl.createCache(folder, extension);

/// For tests, and the fallback when the disk is unavailable.
class MemoryTerrainCache implements TerrainCache {
  final _m = <String, Uint8List>{};
  @override
  Future<Uint8List?> read(String key) async => _m[key];
  @override
  Future<void> write(String key, Uint8List bytes) async => _m[key] = bytes;
}
