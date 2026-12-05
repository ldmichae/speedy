import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_cycling/core/group_ride.dart';
import 'package:indoor_cycling/core/route.dart';
import 'package:indoor_cycling/ui/course_riders.dart';
import 'package:indoor_cycling/ui/group_ride_controller.dart';
import 'package:indoor_cycling/ui/group_ride_screen.dart';
import 'package:indoor_cycling/ui/ride_session.dart';
import 'package:latlong2/latlong.dart';

void main() {
  test('codes are 6 readable characters, and typed ones are tidied', () {
    final c = newGroupCode(Random(1));
    expect(c, hasLength(6));
    expect(parseGroupCode(c), c);
    expect(c, isNot(matches(RegExp('[01IO]'))));
    expect(parseGroupCode(' k7qx2p '), 'K7QX2P');
    expect(parseGroupCode('K7QX'), isNull);
    expect(parseGroupCode('K7QX2P/../x'), isNull);
  });

  test('messages from other riders are checked', () {
    final m = readGroupMessage(
        '{"id":"a","n":"  Ann  ","c":"R|1000","m":120.5,"w":250}')!;
    expect((m.id, m.rider!.name, m.rider!.meters, m.rider!.watts),
        ('a', 'Ann', 120.5, 250));
    expect(readGroupMessage('{"id":"a","left":true}')!.rider, isNull);
    final long = readGroupMessage(
        '{"id":"a","n":"${'x' * 99}","c":"R","m":1,"w":99999}')!;
    expect((long.rider!.name.length, long.rider!.watts), (24, null));
    for (final junk in [
      'nope',
      '[]',
      '{"n":"A","c":"R","m":1}', // no id
      '{"id":"a","n":"A","c":"R","m":-1}',
      '{"id":"a","n":"A","c":"R","m":"far"}',
      42,
    ]) {
      expect(readGroupMessage(junk), isNull, reason: '$junk');
    }
  });

  final route = SavedRoute('Loop', const [LatLng(0, 0), LatLng(0.009, 0)],
      const [LatLng(0, 0), LatLng(0.009, 0)]);

  /// What the room first sends a joiner.
  String hello({bool started = false}) =>
      jsonEncode({'route': route.toJson(), 'max': 2, 'started': started});

  test('the group route survives the trip through the room', () {
    final back = readGroupRoute(hello())!;
    expect((back.route.name, back.max, back.started), ('Loop', 2, false));
    expect(back.route.path, route.path);
    expect(groupRouteMessage(route), startsWith('{"route"'));
    expect(readGroupRoute('{"id":"a","n":"A","c":"R","m":1}'), isNull);
    expect(readGroupRoute('{"route":{"name":"no path"},"max":2}'), isNull);
    expect(readGroupRoute(groupRouteMessage(route)), isNull); // no size
  });

  late StreamController<Object?> incoming;
  late List<String> sent;
  Uri? dialled;
  var refuse = false; // the room turns every connection away
  ProviderContainer open() {
    incoming = StreamController<Object?>();
    sent = [];
    refuse = false;
    final c = ProviderContainer(overrides: [
      groupRideUrlProvider.overrideWithValue(Uri.parse('wss://w.example/room/')),
      groupSocketProvider.overrideWithValue((url) async {
        dialled = url;
        if (refuse) throw Exception('refused');
        return (stream: incoming.stream, send: sent.add, close: () async {});
      }),
    ]);
    addTearDown(c.dispose);
    return c;
  }

  testWidgets('the host waits for everyone, then all count in together',
      (t) async {
    final c = open();
    final group = c.read(groupRideProvider.notifier);
    await group.host('K7QX2P', route, 2, 'Me');
    expect(dialled.toString(),
        matches(r'^wss://w\.example/room/K7QX2P\?host&max=2&key=[A-Z2-9]{24}$'));
    expect(sent.first, groupRouteMessage(route));
    expect(sent[1], '{"n":"Me"}'); // here, not riding yet

    incoming.add('{"id":"a","n":"Ann"}');
    await t.pump();
    expect(c.read(groupRideProvider)!.full, isTrue);
    group.start();
    expect(sent.last, groupStartMessage);
    expect(c.read(groupRideProvider)!.countdown, isNull); // until the room says

    incoming.add(groupStartMessage);
    await t.pump();
    expect(c.read(groupRideProvider)!.countdown, 5);
    await t.pump(const Duration(seconds: 4));
    expect(c.read(groupRideProvider)!.countdown, 1);
    expect(c.read(routeRunProvider), isNull);
    await t.pump(const Duration(seconds: 1));
    expect(c.read(groupRideProvider)!.started, isTrue);
    expect(c.read(routeRunProvider)!.course.name, 'Loop');
    group.leave();
  });

  testWidgets('a joiner gets the route, and riders come and go', (t) async {
    final c = open();
    final group = c.read(groupRideProvider.notifier);
    await group.join('K7QX2P', 'Me');
    expect(dialled.toString(), 'wss://w.example/room/K7QX2P');
    group.start(); // only the host can
    expect(sent.contains(groupStartMessage), isFalse);

    incoming.add(hello());
    await t.pump();
    final g = c.read(groupRideProvider)!;
    expect((g.route!.name, g.max, g.started), ('Loop', 2, false));
    expect(c.read(routeRunProvider), isNull); // waits for the start

    incoming.add('{"id":"a","n":"Ann","c":"R|1000","m":50}');
    await t.pump();
    expect(c.read(groupRideProvider)!.riders['a']!.meters, 50);
    incoming.add('{"id":"a","left":true}');
    await t.pump();
    expect(c.read(groupRideProvider)!.riders, isEmpty);

    await incoming.close(); // the server went away
    await t.pump();
    expect(c.read(groupRideProvider)!.error, isNotNull);
    group.leave();
    expect(c.read(groupRideProvider), isNull);
  });

  testWidgets('joining after the start rides straight away', (t) async {
    final c = open();
    await c.read(groupRideProvider.notifier).join('K7QX2P', 'Me');
    incoming.add(hello(started: true));
    await t.pump(const Duration(seconds: 1));
    expect(c.read(routeRunProvider)!.course.name, 'Loop');
    c.read(groupRideProvider.notifier).leave();
  });

  test('riders on the course keep their slot, and read only when heard',
      () async {
    final c = open();
    await c.read(groupRideProvider.notifier).join('K7QX2P', 'Me');
    incoming.add(hello(started: true));
    await pumpEventQueue();
    final on = courseKey(route);
    incoming
      ..add('{"id":"a","n":"Ann","c":"$on","m":10}')
      ..add('{"id":"b","n":"Bo","c":"$on","m":20}')
      ..add('{"id":"x","n":"Elsewhere","c":"Other|1","m":5}');
    await pumpEventQueue();
    var riders = c.read(courseRidersProvider);
    expect([for (final r in riders) (r.name, r.slot, r.meters)],
        [('Ann', 0, 10.0), ('Bo', 1, 20.0)]);
    final read = riders.last.reading;

    incoming.add('{"id":"a","n":"Ann","c":"$on","m":15}'); // Bo says nothing
    await pumpEventQueue();
    riders = c.read(courseRidersProvider);
    expect(riders.last.reading, read); // no new reading: the World view
    // keeps Bo riding instead of stopping him

    incoming.add('{"id":"a","left":true}');
    await pumpEventQueue();
    riders = c.read(courseRidersProvider);
    expect([for (final r in riders) (r.id, r.slot)], [('group:b', 1)]);

    incoming.add('{"id":"c","n":"Cy","c":"$on","m":0}'); // takes Ann's slot
    await pumpEventQueue();
    expect(c.read(courseRidersProvider).last.slot, 0);
  });

  testWidgets('a host who drops comes back as host, with the same route',
      (t) async {
    final c = open();
    final group = c.read(groupRideProvider.notifier);
    await group.host('K7QX2P', route, 2, 'Me');
    final key = dialled!.queryParameters['key'];
    await incoming.close(); // the connection drops in the lobby
    await t.pump();
    expect(c.read(groupRideProvider)!.error, isNotNull);

    incoming = StreamController<Object?>();
    sent.clear();
    await group.rejoin();
    expect(dialled.toString(), 'wss://w.example/room/K7QX2P?key=$key');
    expect(sent.any((m) => m.startsWith('{"route"')), isFalse); // set already
    incoming.add(hello());
    await t.pump();
    final g = c.read(groupRideProvider)!;
    expect((g.host, g.connected, g.route!.name), (true, true, 'Loop'));
    group.start(); // still the one who starts the ride
    expect(sent.last, groupStartMessage);
    group.leave();
  });

  testWidgets('a host whose rejoin fails keeps their key for the next try',
      (t) async {
    final c = open();
    final group = c.read(groupRideProvider.notifier);
    await group.host('K7QX2P', route, 2, 'Me');
    final key = dialled!.queryParameters['key'];
    await incoming.close();
    await t.pump();

    // The old connection still holds the seat: the key is turned away, and
    // so is a fresh room under the same code (code_taken).
    refuse = true;
    await group.rejoin();
    expect(dialled!.queryParameters.containsKey('host'), isTrue);
    expect(c.read(groupRideProvider)!.error, isNotNull);

    refuse = false;
    incoming = StreamController<Object?>();
    await group.rejoin();
    expect(dialled.toString(), 'wss://w.example/room/K7QX2P?key=$key');
    incoming.add(hello());
    await t.pump();
    expect(c.read(groupRideProvider)!.host, isTrue);
    group.start();
    expect(sent.last, groupStartMessage);
    group.leave();
  });

  testWidgets('a host who drops in the countdown rides on rejoining',
      (t) async {
    final c = open();
    final group = c.read(groupRideProvider.notifier);
    await group.host('K7QX2P', route, 2, 'Me');
    incoming.add(groupStartMessage);
    await t.pump();
    await incoming.close();
    await t.pump();
    incoming = StreamController<Object?>();
    await group.rejoin();
    incoming.add(hello(started: true));
    await t.pump(const Duration(seconds: 1));
    expect(c.read(groupRideProvider)!.started, isTrue);
    expect(c.read(routeRunProvider)!.course.name, 'Loop');
    group.leave();
  });

  testWidgets('the host may start without everyone', (t) async {
    final c = open();
    final group = c.read(groupRideProvider.notifier);
    await group.host('K7QX2P', route, 4, 'Me');
    group.start();
    expect(sent.last, groupStartMessage);
    group.leave();
  });

  test('a server that cannot be reached says so', () async {
    final c = ProviderContainer(overrides: [
      groupRideUrlProvider.overrideWithValue(Uri.parse('wss://w.example/room/')),
      groupSocketProvider.overrideWithValue((_) async => throw Exception()),
    ]);
    addTearDown(c.dispose);
    await c.read(groupRideProvider.notifier).join('K7QX2P', 'Me');
    expect(c.read(groupRideProvider)!.error, isNotNull);
  });

  testWidgets('riding, the standings show everyone front first with gaps',
      (t) async {
    await t.pumpWidget(ProviderScope(
      overrides: [
        routeProgressProvider.overrideWithValue(
            RouteProgress(route, 500, const LatLng(0, 0))),
        groupRidersHereProvider.overrideWithValue({
          'a': const GroupRider('Ann', meters: 620, watts: 250),
          'b': const GroupRider('Bob', meters: 400, slot: 1),
        }),
      ],
      child: const MaterialApp(home: Scaffold(body: GroupStandings())),
    ));
    final names = t
        .widgetList<Text>(find.byType(Text))
        .map((w) => w.data)
        .where(['Ann', 'You', 'Bob'].contains);
    expect(names, ['Ann', 'You', 'Bob']);
    expect(find.text('120 m ahead · 250 W'), findsOneWidget);
    expect(find.text('100 m behind'), findsOneWidget);
  });
}
