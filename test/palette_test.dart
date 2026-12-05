import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_cycling/ui/app_palette.dart';
import 'package:indoor_cycling/ui/preferences_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/stored_prefs.dart';

void main() {
  test('every palette is a dark Material 3 scheme with its own primary', () {
    final primaries = <Color>{};
    for (final p in AppPalette.values) {
      final t = p.theme;
      expect(t.useMaterial3, isTrue);
      expect(t.colorScheme.brightness, Brightness.dark);
      primaries.add(t.colorScheme.primary);
    }
    expect(primaries, hasLength(AppPalette.values.length));
  });

  test('every text role uses tabular figures, in both brightnesses', () {
    for (final t in [AppPalette.teal.theme, AppPalette.teal.lightTheme]) {
      final tt = t.textTheme;
      for (final s in [tt.displayLarge, tt.titleMedium, tt.bodySmall, tt.labelSmall]) {
        expect(s?.fontFeatures, contains(const FontFeature.tabularFigures()));
        expect(s?.color, isNotNull); // theme colours survive the copy
      }
    }
  });

  testWidgets('picking a colour changes the theme and is saved', (tester) async {
    final container = ProviderContainer(overrides: [await storedPrefs()]);
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: Consumer(
        builder: (context, ref, _) => MaterialApp(
          theme: ref.watch(paletteProvider).theme,
          home: const PreferencesScreen(),
        ),
      ),
    ));

    await tester.tap(find.text('Orange'));
    await tester.pumpAndSettle();

    expect(container.read(paletteProvider), AppPalette.orange);
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.theme!.colorScheme.primary,
        AppPalette.orange.theme.colorScheme.primary);
    expect((await SharedPreferences.getInstance()).getString('appPalette'),
        'orange');
  });

  test('a stored palette is restored', () async {
    final c = ProviderContainer(
        overrides: [await storedPrefs({'appPalette': 'purple'})]);
    addTearDown(c.dispose);
    expect(c.read(paletteProvider), AppPalette.purple);
  });
}
