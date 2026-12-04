import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/group_ride.dart';
import '../core/group_socket.dart';
import '../core/prefs.dart';
import '../core/route.dart';
import 'ride_session.dart';
import 'trainer_controller.dart';

/// Where the group ride rooms are, ending in a slash (the code is added):
/// `--dart-define=GROUP_RIDE_URL=wss://<worker>/room/`. Null when not built
/// with one; group rides are then not offered.
final groupRideUrlProvider = Provider<Uri?>((ref) {
  const url = String.fromEnvironment('GROUP_RIDE_URL');
  return url.isEmpty ? null : Uri.parse(url);
});

/// Overridable so tests need no server.
final groupSocketProvider =
    Provider<Future<GroupSocket> Function(Uri)>((ref) => connectGroupSocket);

/// The group you are in. It waits in the lobby until the host starts it
/// (once all [max] riders are in), counts down, then rides [route].
class GroupRide {
  const GroupRide(
    this.code, {
    this.host = false,
    this.route,
    this.max,
    this.connected = false,
    this.error,
    this.riders = const {},
    this.countdown,
    this.started = false,
  });
  final String code;

  /// You started the group, and are the one who starts the ride.
  final bool host;

  /// What the group rides, and how many riders it is for; null until a
  /// joiner hears them from the room.
  final SavedRoute? route;
  final int? max;
  final bool connected;

  /// Why you are not connected, for the rider.
  final String? error;

  /// The other riders, by the id the room gave them.
  final Map<String, GroupRider> riders;

  /// Seconds left before the start, while counting down.
  final int? countdown;
  final bool started;

  /// Riders here, you included.
  int get here => riders.length + 1;
  bool get full => max != null && here >= max!;
  bool get waiting => connected && !started && countdown == null;

  GroupRide copyWith({
    SavedRoute? route,
    int? max,
    Map<String, GroupRider>? riders,
    int? Function()? countdown,
    bool? started,
  }) =>
      GroupRide(code,
          host: host,
          route: route ?? this.route,
          max: max ?? this.max,
          connected: connected,
          error: error,
          riders: riders ?? this.riders,
          countdown: countdown != null ? countdown() : this.countdown,
          started: started ?? this.started);
}

final groupRideProvider =
    NotifierProvider<GroupRideController, GroupRide?>(GroupRideController.new);

class GroupRideController extends Notifier<GroupRide?> {
  static const _nameKey = 'groupRideName';
  static const countdownSeconds = 5;

  /// A rider not heard from for this long has gone.
  static const _stale = Duration(seconds: 10);

  GroupSocket? _socket;
  StreamSubscription<Object?>? _sub;
  Timer? _timer, _countdown;
  String _name = 'Rider';
  String? _key; // the host's, for the room to know them again

  @override
  GroupRide? build() {
    ref.onDispose(_close);
    return null;
  }

  /// The name you last rode under.
  String get savedName => ref.read(prefsProvider)?.getString(_nameKey) ?? '';

  /// Starts group [code] for [max] riders on [route], and waits in its lobby.
  Future<void> host(
      String code, SavedRoute route, int max, String name) async {
    final key = newHostKey();
    await _connect(GroupRide(code, host: true, route: route, max: max), name,
        '$code?host&max=$max&key=$key',
        sendRoute: true);
    // Only a room made with the new key replaces the old one: a rejoin whose
    // fresh room was refused still has the old room, which knows the old key.
    final g = state;
    if (g != null && g.code == code && g.host && g.connected) _key = key;
  }

  /// Joins group [code], leaving any group you were in.
  Future<void> join(String code, String name) =>
      _connect(GroupRide(code), name, code);

  /// After a lost connection: back into the group, as its host if you were.
  Future<void> rejoin() async {
    final g = state;
    if (g == null) return;
    if (g.host && _key != null) {
      await _connect(
          GroupRide(g.code,
              host: true, route: g.route, max: g.max, started: g.started),
          _name,
          '${g.code}?key=$_key');
    } else {
      await join(g.code, _name);
    }
    // Everyone else left meanwhile, and the group with them: start it again.
    if (state?.error != null && g.host && !g.started) {
      await host(g.code, g.route!, g.max!, _name);
    }
  }

  /// The host starts the ride for everyone who is in; without waiting for
  /// the rest, if someone does not show.
  void start() {
    final g = state;
    if (g == null || !g.host || !g.waiting) return;
    _socket?.send(groupStartMessage); // the room sends it back to us too
  }

  /// Into the room at [path] (the code and its query) as [g]; [sendRoute]
  /// when starting the group.
  Future<void> _connect(GroupRide g, String name, String path,
      {bool sendRoute = false}) async {
    leave();
    final url = ref.read(groupRideUrlProvider);
    if (url == null) return;
    _name = name.trim().isEmpty ? 'Rider' : name.trim();
    ref.read(prefsProvider)?.setString(_nameKey, _name).catchError((_) => false);
    state = g;
    final GroupSocket s;
    try {
      s = await ref.read(groupSocketProvider)(url.resolve(path));
    } catch (_) {
      if (identical(state, g)) {
        state = GroupRide(g.code,
            host: g.host,
            route: g.route,
            max: g.max,
            started: g.started,
            error: sendRoute
                ? 'Could not start the group. Check your connection.'
                : 'Could not join ${g.code}. Check the code: the group may '
                    'have ended, or be full.');
      }
      return;
    }
    if (!identical(state, g)) {
      s.close(); // left (or joined another) while connecting
      return;
    }
    _socket = s;
    _sub = s.stream.listen(_receive,
        onDone: _lost, onError: (_) => _lost(), cancelOnError: true);
    if (sendRoute) s.send(groupRouteMessage(g.route!));
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    state = GroupRide(g.code,
        host: g.host,
        route: g.route,
        max: g.max,
        started: g.started,
        connected: true);
    _tick(); // say you are here straight away
  }

  void leave() {
    _close();
    state = null;
  }

  void _close() {
    _timer?.cancel();
    _countdown?.cancel();
    _sub?.cancel();
    _socket?.close().catchError((_) {});
    _timer = _countdown = null;
    _sub = null;
    _socket = null;
  }

  // shortcut: no automatic reconnect; the rider presses Join again. Add
  // backoff retries if drops turn out to be common.
  void _lost() {
    final g = state;
    _close();
    if (g != null) {
      state = GroupRide(g.code,
          host: g.host,
          route: g.route,
          max: g.max,
          started: g.started,
          error: 'Lost the connection. Join again to carry on.');
    }
  }

  void _receive(Object? text) {
    final g = state;
    if (g == null) return;
    if (text == groupStartMessage) return _startCountdown();
    if (readGroupRoute(text) case final hello?) {
      // The group's route is set once: a host back after a drop keeps theirs.
      if (g.route == null) {
        state = g.copyWith(route: hello.route, max: hello.max);
      }
      if (hello.started && !g.started) _go(late: true);
      return;
    }
    final msg = readGroupMessage(text);
    if (msg == null) return;
    final riders = {...g.riders};
    if (msg.rider case final r?) {
      final taken = {for (final x in riders.values) x.slot};
      var slot = riders[msg.id]?.slot ?? 0;
      if (!riders.containsKey(msg.id)) {
        while (taken.contains(slot)) {
          slot++;
        }
      }
      riders[msg.id] = r.heard(slot, DateTime.now());
    } else {
      riders.remove(msg.id);
    }
    state = g.copyWith(riders: riders);
  }

  void _startCountdown() {
    final g = state;
    if (g == null || !g.waiting || g.route == null) return;
    state = g.copyWith(countdown: () => countdownSeconds);
    _countdown = Timer.periodic(const Duration(seconds: 1), (t) {
      final left = (state?.countdown ?? 1) - 1;
      if (left > 0) {
        state = state?.copyWith(countdown: () => left);
      } else {
        t.cancel();
        _go();
      }
    });
  }

  /// Off the line: everyone starts the group route from its start. Joining
  /// [late] rides straight in, carrying on if you were on it already (back
  /// after a dropped connection).
  void _go({bool late = false}) {
    final g = state;
    if (g == null || g.route == null) return;
    state = g.copyWith(countdown: () => null, started: true);
    final on = ref.read(routeRunProvider)?.course;
    if (late && on != null && courseKey(on) == courseKey(g.route!)) return;
    ref.read(rideSessionProvider.notifier).startRoute(g.route!, simulate: true);
  }

  /// Once a second: tells the group you are here (and where you are, once
  /// riding), and forgets riders who went quiet.
  void _tick() {
    final p = ref.read(routeProgressProvider);
    final watts = ref.read(trainerControllerProvider).smoothedPower?.round();
    _socket?.send(p == null || !(state?.started ?? false)
        ? groupUpdate(_name, watts: watts)
        : groupUpdate(_name,
            course: courseKey(p.course), meters: p.meters, watts: watts));
    final g = state;
    final old = DateTime.now().subtract(_stale);
    bool quiet(GroupRider r) => r.heardAt?.isBefore(old) ?? true;
    if (g == null || !g.riders.values.any(quiet)) return;
    state = g.copyWith(riders: {...g.riders}..removeWhere((_, r) => quiet(r)));
  }
}

/// The riders in your group on the course you are riding, by their id.
final groupRidersHereProvider = Provider<Map<String, GroupRider>>((ref) {
  final course = ref.watch(routeProgressProvider.select((p) => p?.course));
  final riders = ref.watch(groupRideProvider.select((g) => g?.riders));
  if (course == null || riders == null) return const {};
  final key = courseKey(course);
  return {
    for (final MapEntry(key: id, value: r) in riders.entries)
      if (r.course == key) id: r
  };
});
