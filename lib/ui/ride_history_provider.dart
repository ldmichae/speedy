import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/json_store.dart';
import '../core/ride_record.dart';

final rideHistoryStoreProvider =
    Provider<JsonStore>((ref) => createJsonStore('history', webSupported: false));

final rideHistoryProvider =
    AsyncNotifierProvider<RideHistory, List<RideRecord>>(RideHistory.new);

/// Saved rides, newest first. Unreadable records are skipped rather than
/// hiding the whole history. The one place rides are added and deleted.
class RideHistory extends AsyncNotifier<List<RideRecord>> {
  JsonStore get _store => ref.read(rideHistoryStoreProvider);

  @override
  Future<List<RideRecord>> build() async {
    final raw = await ref.watch(rideHistoryStoreProvider).loadAll();
    final rides = <RideRecord>[];
    for (final json in raw) {
      try {
        rides.add(RideRecord.fromJson(jsonDecode(json) as Map<String, Object?>));
      } catch (_) {}
    }
    rides.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    return rides;
  }

  /// Saves [ride], replacing any record with its id. Throws if the store
  /// cannot write (as on web).
  Future<void> add(RideRecord ride) async {
    await _store.save(ride.id, jsonEncode(ride.toJson()));
    ref.invalidateSelf();
  }

  /// Throws if the store cannot delete.
  Future<void> delete(String id) async {
    await _store.delete(id);
    ref.invalidateSelf();
  }
}
