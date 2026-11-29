import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/ride_export.dart';
import '../core/rider_profile.dart';
import '../core/units.dart';
import 'app_palette.dart';
import 'coach_controller.dart';
import 'coach_screen.dart' show manageUsageUrl;
import '../core/openrouter.dart';
import 'credits.dart';
import 'layout.dart';
import 'navigation.dart';
import 'plan_controller.dart';
import 'recorder_controller.dart';
import 'rider_profile_controller.dart';
import 'trainer_controller.dart';
import 'update_banner.dart';
import 'units_controller.dart';

/// Set-and-forget settings. Add a new setting as another [_Section].
class PreferencesScreen extends ConsumerWidget {
  const PreferencesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final format = ref.watch(rideFormatProvider);
    final appearance = const _Section(
      title: 'Appearance',
      description: 'Colour palette and brightness for the app.',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ThemeModeChooser(),
        SizedBox(height: 16),
        PaletteChooser(),
      ]),
    );
    final recording = _Section(
      title: 'Recording',
      description: 'File format used when you save a ride. '
          'FIT uploads to Strava and Garmin; CSV also keeps the '
          'ERG target.',
      child: SegmentedButton<RideFormat>(
        segments: [
          for (final f in RideFormat.values)
            ButtonSegment(value: f, label: Text(f.label)),
        ],
        selected: {format},
        onSelectionChanged: (s) =>
            ref.read(rideFormatProvider.notifier).set(s.first),
      ),
    );
    final units = _Section(
      title: 'Units',
      description: 'Ride data covers speed and distance; body '
          'measurements cover height and weight. Saved rides and '
          'exported files always use metric.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _UnitsPicker(
            key: const Key('rideUnits'),
            label: 'Ride data',
            value: ref.watch(rideUnitsProvider),
            onChanged: ref.read(rideUnitsProvider.notifier).set,
          ),
          const SizedBox(height: 16),
          _UnitsPicker(
            key: const Key('bodyUnits'),
            label: 'Body measurements',
            value: ref.watch(bodyUnitsProvider),
            onChanged: ref.read(bodyUnitsProvider.notifier).set,
          ),
        ],
      ),
    );
    final profile = const _Section(
      title: 'Rider profile',
      description: 'Used to estimate calories burned. Estimates '
          'stay blank until every field is filled in.',
      child: _RiderProfileForm(),
    );

    const supportSection = _Section(
      title: 'Support',
      description: 'Like the app? A coffee helps keep it going.',
      child: CoffeeButton(),
    );
    const updatesSection = _Section(
      title: 'Updates',
      description: 'The app also checks for a new release when it starts.',
      child: UpdateCheckButton(),
    );
    const creditsSection = _Section(
      title: 'Credits',
      description: 'Map, route and elevation data come from these projects. '
          'Tap one to read its terms.',
      child: CreditsList(),
    );
    const training = _Section(
      title: 'Training',
      description: 'Your FTP, in watts. Workout plans can set steps as a '
          'percent of it.',
      child: _FtpField(),
    );

    final vendor = ref.watch(coachVendorProvider);
    final coach = _Section(
      title: 'AI coach',
      description: switch (vendor) {
        CoachVendor.chatgpt => 'Needs a paid ChatGPT plan (Go, Plus, Pro or '
            'Business); the free plan can sign in but cannot be used for the '
            'coach. Questions count toward your plan usage: on Plus that is the '
            'same five-hour limit ChatGPT itself uses, shared with other apps. '
            'Nothing extra is charged.\n\n'
            'Summaries of your saved rides are sent to OpenAI when you ask a '
            'question. Your sign-in is kept in the system keychain.',
        CoachVendor.openrouter => 'Works with a free OpenRouter account '
            '(openrouter.ai): free models allow 50 requests a day, or 1,000 '
            'once you have bought \$10 of credit, and a question can take '
            'several. Paid models use your OpenRouter credit. One account '
            'reaches Qwen, Mistral, Llama, DeepSeek and more.\n\n'
            'Summaries of your saved rides are sent to OpenRouter and the '
            "model's provider when you ask a question. Free models' providers "
            'may keep or train on prompts. The key is kept in the system keychain.',
        CoachVendor.claude => 'Needs an Anthropic API account '
            '(console.anthropic.com) with prepaid credit. This is separate '
            'from Claude.ai plans: Free, Pro and Max subscriptions do not pay '
            'for it. You pay per question, usually a few cents.\n\n'
            'Summaries of your saved rides are sent to Anthropic when you ask '
            'a question. The key is kept in the system keychain.',
      },
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SegmentedButton<CoachVendor>(
          segments: [
            for (final v in CoachVendor.values)
              ButtonSegment(value: v, label: Text(v.label)),
          ],
          selected: {vendor},
          onSelectionChanged: (s) =>
              ref.read(coachVendorProvider.notifier).set(s.first),
        ),
        const SizedBox(height: 16),
        switch (vendor) {
          CoachVendor.claude => const _ApiKeyField(),
          CoachVendor.chatgpt => const _ChatGptSignIn(),
          CoachVendor.openrouter => const _OpenRouterConnect(),
        },
      ]),
    );

    final developer = _Section(
      title: 'Developer',
      description: 'Ride without a trainer: a simulated one produces '
          'readings, so you can try the app or test a change.',
      child: Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          onPressed: () {
            ref.read(trainerControllerProvider.notifier).connectSimulated();
            ref.read(pageProvider.notifier).state = AppPage.ride;
          },
          icon: const Icon(Icons.science_outlined),
          label: const Text('Use simulated trainer'),
        ),
      ),
    );

    Widget stack(List<Widget> sections) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < sections.length; i++) ...[
            if (i > 0) const SizedBox(height: 24),
            sections[i],
          ],
        ]);

    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(builder: (context, box) {
          final wide = isWideLayout(box.maxWidth);
          return Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: wide ? 1100 : 720),
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (wide)
                    // Short settings on the left, the longer profile form on the right.
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(child: stack([appearance, recording, training, if (!kIsWeb) coach, updatesSection, supportSection, creditsSection, developer])),
                      const SizedBox(width: 24),
                      Expanded(child: stack([units, profile])),
                    ])
                  else
                    stack([appearance, recording, training, if (!kIsWeb) coach, units, profile, updatesSection, supportSection, creditsSection, developer]),
                ],
              ),
            ),
          );
        }),
      ),
    );
  }
}


/// Sign in or out of ChatGPT for the coach.
class _ChatGptSignIn extends ConsumerStatefulWidget {
  const _ChatGptSignIn();

  @override
  ConsumerState<_ChatGptSignIn> createState() => _ChatGptSignInState();
}

class _ChatGptSignInState extends ConsumerState<_ChatGptSignIn> {
  bool _busy = false;
  String? _note;

  Future<void> _run(Future<String?> Function() action) async {
    setState(() {
      _busy = true;
      _note = null;
    });
    String? note;
    try {
      note = await action();
    } catch (e) {
      note = '$e'.replaceFirst('Bad state: ', '');
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _note = note;
      });
    }
  }

  Future<String?> _signIn() async {
    final hadPlan = ref.read(chatGptSessionProvider).value?.planUsage == true;
    final stored = await ref.read(chatGptSessionProvider.notifier).signIn();
    final s = ref.read(chatGptSessionProvider).value;
    if (s != null && s.planUsage && !hadPlan && mounted) {
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text("You're using your ChatGPT plan"),
          content: const Text('Questions you ask the coach count toward your '
              'ChatGPT plan usage. You can see and limit that usage in ChatGPT settings.'),
          actions: [
            FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Got it')),
          ],
        ),
      );
    }
    if (!stored) return 'Could not save to the system keychain; you stay signed in until the app closes.';
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(chatGptSessionProvider).value;
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (s == null)
        FilledButton.icon(
          onPressed: _busy ? null : () => _run(_signIn),
          icon: const Icon(Icons.login),
          label: const Text('Continue with ChatGPT'),
        )
      else ...[
        Text('Signed in${s.email == null ? '' : ' as ${s.email}'}.'),
        if (!s.planUsage) ...[
          const SizedBox(height: 8),
          const Text("You didn't allow the app to use your ChatGPT plan, so the coach can't answer."),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _busy ? null : () => _run(_signIn),
            child: const Text('Continue with ChatGPT again'),
          ),
        ],
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          OutlinedButton(
            onPressed: _busy
                ? null
                : () => _run(() async => await ref.read(chatGptSessionProvider.notifier).signOut()
                    ? null
                    : 'Signed out here, but OpenAI did not confirm it. You can also '
                        'disconnect the app in ChatGPT settings.'),
            child: const Text('Sign out'),
          ),
          TextButton(
            onPressed: () => ref.read(urlOpenerProvider)(Uri.parse(manageUsageUrl)),
            child: const Text('Manage usage'),
          ),
        ]),
      ],
      if (_busy) ...[
        const SizedBox(height: 8),
        Text('Finish signing in in your browser…', style: theme.textTheme.bodySmall),
      ],
      if (_note != null) ...[
        const SizedBox(height: 8),
        Text(_note!, style: TextStyle(color: theme.colorScheme.error)),
      ],
    ]);
  }
}

/// Connect OpenRouter and pick the model.
class _OpenRouterConnect extends ConsumerStatefulWidget {
  const _OpenRouterConnect();

  @override
  ConsumerState<_OpenRouterConnect> createState() => _OpenRouterConnectState();
}

class _OpenRouterConnectState extends ConsumerState<_OpenRouterConnect> {
  bool _busy = false;
  String? _note;

  Future<void> _connect() async {
    setState(() {
      _busy = true;
      _note = null;
    });
    String? note;
    try {
      final key = await openRouterSignIn(openBrowser: ref.read(openRouterBrowserProvider));
      if (!await ref.read(openRouterKeyProvider.notifier).set(key)) {
        note = 'Could not save to the system keychain; you stay connected until the app closes.';
      }
    } catch (e) {
      note = '$e'.replaceFirst('Bad state: ', '');
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _note = note;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final key = ref.watch(openRouterKeyProvider).value;
    final theme = Theme.of(context);
    final models = ref.watch(openRouterModelsProvider);
    final chosen = ref.watch(openRouterModelProvider);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (key == null)
        FilledButton.icon(
          onPressed: _busy ? null : _connect,
          icon: const Icon(Icons.login),
          label: const Text('Connect OpenRouter'),
        )
      else ...[
        models.when(
          loading: () => const Text('Loading models…'),
          error: (e, _) => Text('Could not load models: $e',
              style: TextStyle(color: theme.colorScheme.error)),
          data: (list) => DropdownButtonFormField<String?>(
            initialValue: list.any((m) => m.id == chosen) ? chosen : null,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Model', border: OutlineInputBorder()),
            items: [
              const DropdownMenuItem(value: null, child: Text('First free model (automatic)')),
              for (final m in list)
                DropdownMenuItem(
                  value: m.id,
                  child: Text('${m.name}${m.free ? '' : ' (paid)'}', overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: ref.read(openRouterModelProvider.notifier).set,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          OutlinedButton(
            onPressed: () async {
              await ref.read(openRouterKeyProvider.notifier).set(null);
              if (mounted) {
                setState(() => _note = 'Disconnected here. The key still exists on '
                    'your OpenRouter account; delete it in OpenRouter settings to revoke it.');
              }
            },
            child: const Text('Disconnect'),
          ),
          TextButton(
            onPressed: () => ref.read(urlOpenerProvider)(Uri.parse(openRouterKeysUrl)),
            child: const Text('OpenRouter keys'),
          ),
        ]),
      ],
      if (_busy) ...[
        const SizedBox(height: 8),
        Text('Finish connecting in your browser…', style: theme.textTheme.bodySmall),
      ],
      if (_note != null) ...[
        const SizedBox(height: 8),
        Text(_note!, style: TextStyle(color: theme.colorScheme.error)),
      ],
    ]);
  }
}

/// Paste, replace or remove the Anthropic key. The saved key is never shown.
class _ApiKeyField extends ConsumerStatefulWidget {
  const _ApiKeyField();

  @override
  ConsumerState<_ApiKeyField> createState() => _ApiKeyFieldState();
}

class _ApiKeyFieldState extends ConsumerState<_ApiKeyField> {
  final _c = TextEditingController();
  String? _note;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Future<void> _set(String? key) async {
    final stored = await ref.read(apiKeyProvider.notifier).set(key);
    if (!mounted) return;
    _c.clear();
    setState(() => _note = stored
        ? null
        : 'Could not save to the system keychain; the key works until the app closes.');
  }

  @override
  Widget build(BuildContext context) {
    final saved = ref.watch(apiKeyProvider).value != null;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(
          child: TextField(
            key: const Key('apiKey'),
            controller: _c,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: saved ? 'Key saved. Paste a new one to replace it' : 'Anthropic API key',
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (v) => _set(v),
          ),
        ),
        const SizedBox(width: 8),
        FilledButton(
          onPressed: _c.text.trim().isEmpty ? null : () => _set(_c.text),
          child: const Text('Save'),
        ),
        if (saved) ...[
          const SizedBox(width: 8),
          TextButton(onPressed: () => _set(null), child: const Text('Remove')),
        ],
      ]),
      if (_note != null) ...[
        const SizedBox(height: 8),
        Text(_note!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ],
    ]);
  }
}

class _FtpField extends ConsumerStatefulWidget {
  const _FtpField();

  @override
  ConsumerState<_FtpField> createState() => _FtpFieldState();
}

class _FtpFieldState extends ConsumerState<_FtpField> {
  late final _c = TextEditingController(
      text: ref.read(ftpProvider)?.toString() ?? '');

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final (lo, hi) = FtpController.range;
    final v = int.tryParse(_c.text);
    final ok = v != null && v >= lo && v <= hi;
    return TextField(
      key: const Key('ftp'),
      controller: _c,
      keyboardType: TextInputType.number,
      decoration: InputDecoration(
        labelText: 'FTP',
        suffixText: 'W',
        errorText: _c.text.isEmpty || ok ? null : 'Enter $lo–$hi',
        border: const OutlineInputBorder(),
      ),
      onChanged: (text) {
        final v = int.tryParse(text);
        ref.read(ftpProvider.notifier)
            .set(v != null && v >= lo && v <= hi ? v : null);
        setState(() {});
      },
    );
  }
}

class _UnitsPicker extends StatelessWidget {
  const _UnitsPicker({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final UnitSystem value;
  final ValueChanged<UnitSystem> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      Expanded(child: Text(label)),
      SegmentedButton<UnitSystem>(
        segments: [
          for (final u in UnitSystem.values)
            ButtonSegment(value: u, label: Text(u.label)),
        ],
        selected: {value},
        onSelectionChanged: (s) => onChanged(s.first),
      ),
    ]);
  }
}

class _RiderProfileForm extends ConsumerStatefulWidget {
  const _RiderProfileForm();

  @override
  ConsumerState<_RiderProfileForm> createState() => _RiderProfileFormState();
}

class _RiderProfileFormState extends ConsumerState<_RiderProfileForm> {
  // Height is `_cm` in metric, `_feet` + `_inches` in imperial.
  final _cm = TextEditingController();
  final _feet = TextEditingController();
  final _inches = TextEditingController();
  final _weight = TextEditingController();
  final _age = TextEditingController();

  @override
  void initState() {
    super.initState();
    _fill(ref.read(bodyUnitsProvider));
  }

  @override
  void dispose() {
    for (final c in [_cm, _feet, _inches, _weight, _age]) {
      c.dispose();
    }
    super.dispose();
  }

  static String _trim(double v) {
    final s = v.toStringAsFixed(1);
    return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
  }

  /// Shows the stored (metric) profile in [units].
  void _fill(UnitSystem units) {
    final p = ref.read(riderProfileProvider);
    _age.text = p.age?.toString() ?? '';
    if (units == UnitSystem.metric) {
      _cm.text = p.heightCm?.toString() ?? '';
      _weight.text = p.weightKg == null ? '' : _trim(p.weightKg!);
      _feet.clear();
      _inches.clear();
    } else {
      final h = p.heightCm == null ? null : cmToFeetInches(p.heightCm!);
      _feet.text = h?.$1.toString() ?? '';
      _inches.text = h?.$2.toString() ?? '';
      _weight.text = p.weightKg == null ? '' : _trim(kgToPounds(p.weightKg!));
      _cm.clear();
    }
  }

  static num? _inRange(num? v, (int, int) range) =>
      v != null && v >= range.$1 && v <= range.$2 ? v : null;

  int? _heightCm(UnitSystem units) {
    if (units == UnitSystem.metric) {
      return _inRange(int.tryParse(_cm.text), RiderProfile.heightRange)?.toInt();
    }
    final ft = int.tryParse(_feet.text);
    final inch = _inches.text.isEmpty ? 0.0 : double.tryParse(_inches.text);
    if (ft == null || inch == null || ft < 0 || inch < 0 || inch >= 12) return null;
    return _inRange(feetInchesToCm(ft, inch), RiderProfile.heightRange)?.toInt();
  }

  double? _weightKg(UnitSystem units) {
    final v = double.tryParse(_weight.text);
    if (v == null) return null;
    final kg = units == UnitSystem.metric ? v : poundsToKg(v);
    return _inRange(kg, RiderProfile.weightRange)?.toDouble();
  }

  void _changed() {
    final units = ref.read(bodyUnitsProvider);
    ref.read(riderProfileProvider.notifier).update(RiderProfile(
          heightCm: _heightCm(units),
          weightKg: _weightKg(units),
          age: _inRange(int.tryParse(_age.text), RiderProfile.ageRange)?.toInt(),
          sex: ref.read(riderProfileProvider).sex,
        ));
    setState(() {}); // refresh error texts
  }

  String? _heightError(UnitSystem units) {
    final typed = units == UnitSystem.metric
        ? _cm.text.isNotEmpty
        : _feet.text.isNotEmpty || _inches.text.isNotEmpty;
    if (!typed || _heightCm(units) != null) return null;
    final (lo, hi) = RiderProfile.heightRange;
    return units == UnitSystem.metric ? 'Enter $lo–$hi' : 'Out of range';
  }

  String? _weightError(UnitSystem units) {
    if (_weight.text.isEmpty || _weightKg(units) != null) return null;
    final (lo, hi) = RiderProfile.weightRange;
    return units == UnitSystem.metric
        ? 'Enter $lo–$hi'
        : 'Enter ${kgToPounds(lo.toDouble()).ceil()}–${kgToPounds(hi.toDouble()).floor()}';
  }

  String? _ageError() {
    if (_age.text.isEmpty ||
        _inRange(int.tryParse(_age.text), RiderProfile.ageRange) != null) {
      return null;
    }
    final (lo, hi) = RiderProfile.ageRange;
    return 'Enter $lo–$hi';
  }

  @override
  Widget build(BuildContext context) {
    final units = ref.watch(bodyUnitsProvider);
    // Same stored values, shown in the new units.
    ref.listen(bodyUnitsProvider, (_, next) => setState(() => _fill(next)));
    final sex = ref.watch(riderProfileProvider.select((p) => p.sex));
    final imperial = units == UnitSystem.imperial;

    Widget field(String label, String suffix, TextEditingController c,
            {String? error, bool decimal = false}) =>
        Expanded(
          child: TextField(
            controller: c,
            keyboardType: TextInputType.numberWithOptions(decimal: decimal),
            decoration: InputDecoration(
              labelText: label,
              suffixText: suffix,
              errorText: error,
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) => _changed(),
          ),
        );
    const gap = SizedBox(width: 12);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (imperial) ...[
            field('Height', 'ft', _feet, error: _heightError(units)),
            gap,
            field('Inches', 'in', _inches, decimal: true),
          ] else
            field('Height', 'cm', _cm, error: _heightError(units)),
          gap,
          field('Weight', imperial ? 'lb' : 'kg', _weight,
              error: _weightError(units), decimal: true),
          gap,
          field('Age', 'years', _age, error: _ageError()),
        ]),
        const SizedBox(height: 16),
        SegmentedButton<Sex>(
          emptySelectionAllowed: true,
          segments: [
            for (final s in Sex.values) ButtonSegment(value: s, label: Text(s.label)),
          ],
          selected: {if (sex != null) sex},
          onSelectionChanged: (s) {
            if (s.isEmpty) return;
            final current = ref.read(riderProfileProvider);
            ref.read(riderProfileProvider.notifier).update(current.copyWith(sex: s.first));
          },
        ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.description,
    required this.child,
  });

  final String title;
  final String description;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(description, style: theme.textTheme.bodySmall),
            const SizedBox(height: 16),
            child,
          ],
        ),
      ),
    );
  }
}
