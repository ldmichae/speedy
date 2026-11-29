import 'dart:convert';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/elevation.dart';
import '../core/json_store.dart';
import '../core/route.dart';
import '../core/route_service.dart';
import '../core/tour.dart';
import 'elevation_service.dart';

/// Overridable so tests do not touch the filesystem.
final tourStoreProvider =
    Provider<JsonStore>((ref) => createJsonStore('tours'));

final toursProvider =
    AsyncNotifierProvider<ToursController, List<Tour>>(ToursController.new);

class ToursController extends AsyncNotifier<List<Tour>> {
  @override
  Future<List<Tour>> build() async {
    final raw = await ref.read(tourStoreProvider).loadAll();
    final tours = <Tour>[];
    for (final s in raw) {
      try {
        final t = Tour.fromJson(jsonDecode(s));
        if (t != null)
          tours.add(t); // an unreadable tour must not hide the rest
      } catch (_) {}
    }
    tours.sort((a, b) => a.id.compareTo(b.id));
    return tours;
  }

  List<Tour> get _tours => state.valueOrNull ?? const [];

  Tour? byId(String id) => _tours.where((t) => t.id == id).firstOrNull;

  /// Saves [t] (new or changed). Throws if the store cannot write.
  Future<void> upsert(Tour t) async {
    await ref.read(tourStoreProvider).save(t.id, jsonEncode(t.toJson()));
    final i = _tours.indexWhere((x) => x.id == t.id);
    state = AsyncData(i < 0 ? [..._tours, t] : ([..._tours]..[i] = t));
  }

  // Every edit below goes on top of the tour as it is now, never a copy a
  // screen held: elevation may have loaded, or a ride ticked a stage off,
  // while an editor was open.

  /// Makes and saves a new tour of [stages].
  Future<Tour> create(String name, List<SavedRoute> stages) async {
    final t = Tour(DateTime.now().millisecondsSinceEpoch.toString(), name, stages);
    await upsert(t);
    return t;
  }

  Future<void> addStage(String id, SavedRoute stage) async {
    final t = byId(id);
    if (t != null) await upsert(t.withAddedStage(stage));
  }

  /// Replaces stage [index]. A stage handed back unchanged without elevation
  /// keeps any that loaded meanwhile.
  Future<void> replaceStage(String id, int index, SavedRoute stage) async {
    final t = byId(id);
    if (t == null || index >= t.stageCount) return;
    final now = t.stage(index);
    final keep = stage.elevation == null &&
        now.elevation != null &&
        listEquals(stage.path, now.path);
    await upsert(t.withStage(
        index, keep ? stage.withElevation(now.elevation) : stage));
  }

  Future<void> removeStage(String id, int index) async {
    final t = byId(id);
    if (t == null || index >= t.stageCount || t.stageCount == 1) return;
    await upsert(t.withoutStage(index));
  }

  Future<void> delete(String id) async {
    await ref.read(tourStoreProvider).delete(id);
    state = AsyncData([..._tours.where((t) => t.id != id)]);
  }

  /// Stores a looked-up profile on one stage, on top of the tour as it is
  /// now (the tour may have been edited while the lookup ran).
  Future<void> setStageElevation(
      String id, int index, ElevationProfile e) async {
    final t = byId(id);
    if (t == null || index >= t.stageCount) return;
    await upsert(t.withStage(index, t.stage(index).withElevation(e)));
  }

  /// Where the next ride of this tour starts (null: a stage's start).
  Future<void> setResume(String id, double? at) async {
    final t = byId(id);
    if (t == null || t.resumeAt == at) return;
    await upsert(t.withResume(at));
  }

  Future<void> markCompleted(String id, int index) async {
    final t = byId(id);
    if (t == null || t.completed.contains(index)) return;
    await upsert(t.withCompleted(index));
  }
}

/// A stage whose elevation is being fetched, or whose fetch failed.
class StageLoad {
  const StageLoad.loading()
      : loading = true,
        message = null;
  const StageLoad.failed(this.message) : loading = false;
  final bool loading;
  final String? message;
}

final tourElevationProvider =
    NotifierProvider<TourElevation, Map<String, StageLoad>>(TourElevation.new);

String stageKey(String tourId, int index) => '$tourId#$index';

/// Fetches stage elevation only when asked (a button) or when a ride is about
/// to need it. Never retries by itself: a failed stage stays failed until
/// the rider taps Load again, and a rate limit blocks all lookups until it
/// has passed.
class TourElevation extends Notifier<Map<String, StageLoad>> {
  @override
  Map<String, StageLoad> build() => {};

  /// Called each second of a tour ride: have the stage you are in, and (from
  /// 70% through it) the next one, ready. A stage that already failed is left
  /// alone until the rider asks again.
  void prefetch(Tour c, double meters) {
    final i = c.stageAt(meters);
    final into = (meters - c.stageStart(i)) / c.stage(i).lengthMeters;
    for (final idx in [i, if (into >= 0.7 && i + 1 < c.stageCount) i + 1]) {
      if (c.stage(idx).elevation == null && state[stageKey(c.id, idx)] == null) {
        load(c.id, idx);
      }
    }
  }

  void _set(String key, StageLoad? s) {
    final next = {...state};
    s == null ? next.remove(key) : next[key] = s;
    state = next;
  }

  Future<void> load(String tourId, int index) async {
    final key = stageKey(tourId, index);
    if (state[key]?.loading ?? false) return;
    final tour = ref.read(toursProvider.notifier).byId(tourId);
    if (tour == null ||
        index >= tour.stageCount ||
        tour.stage(index).elevation != null) {
      return;
    }
    final service = ref.read(elevationServiceProvider);
    _set(key, const StageLoad.loading());
    try {
      final e = await service.profile(tour.stage(index));
      await ref
          .read(toursProvider.notifier)
          .setStageElevation(tourId, index, e);
      _set(key, null);
    } on ElevationRateLimited catch (e) {
      _set(key, StageLoad.failed(_busy(e.retryAfter)));
    } catch (_) {
      _set(key, const StageLoad.failed('Could not load elevation.'));
    }
  }

  String _busy(Duration d) =>
      'The elevation service is busy. Try again in ${(d.inSeconds / 60).ceil()} min.';

  /// Every stage that has none yet, one after another (stops if rate limited).
  Future<void> loadAll(String tourId) async {
    final tour = ref.read(toursProvider.notifier).byId(tourId);
    if (tour == null) return;
    for (var i = 0; i < tour.stageCount; i++) {
      if (tour.stage(i).elevation != null) continue;
      await load(tourId, i);
      if (ref.read(elevationServiceProvider).blockedFor != null) return;
    }
  }
}
