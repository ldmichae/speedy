import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_cycling/core/plan.dart';
import 'package:indoor_cycling/ui/plan_screen.dart';
import 'package:indoor_cycling/ui/ride_session.dart';

void main() {
  testWidgets('the plan bar fits a narrow phone with large text', (t) async {
    t.view.physicalSize = const Size(320, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(ProviderScope(
      overrides: [
        planRunProvider.overrideWithValue(PlanRun(
            'A long workout name', const [
          PlanStep(60, 250),
          PlanStep(300, 0, null, true),
        ], 0, 10)),
      ],
      child: const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
              size: Size(320, 800), textScaler: TextScaler.linear(2)),
          child: Scaffold(body: SingleChildScrollView(child: PlanBar())),
        ),
      ),
    ));
    expect(t.takeException(), isNull); // no overflow
    expect(find.text('250 W'), findsOneWidget);
    expect(find.text('Next: Free, on gears · 05:00'), findsOneWidget);
  });
}
