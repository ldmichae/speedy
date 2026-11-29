import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/prefs.dart';
import 'ui/app_palette.dart';
import 'ui/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Before the first frame, so no setting is ever read before it loads.
  final stored = await prefs();
  runApp(ProviderScope(
      overrides: [prefsProvider.overrideWithValue(stored)],
      child: const IndoorCyclingApp()));
}

class IndoorCyclingApp extends ConsumerWidget {
  const IndoorCyclingApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp(
      title: 'Indoor Cycling',
      debugShowCheckedModeBanner: false,
      theme: ref.watch(paletteProvider).lightTheme,
      darkTheme: ref.watch(paletteProvider).theme,
      themeMode: ref.watch(themeModeProvider),
      home: const HomeScreen(),
    );
  }
}
