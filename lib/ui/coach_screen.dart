import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/chatgpt_auth.dart';
import 'coach_controller.dart';
import 'credits.dart';
import 'navigation.dart';

const manageUsageUrl = 'https://chatgpt.com/settings/usage';

/// The text the model or the rider wrote in [m], in either vendor's format
/// (Claude messages, OpenAI Responses items). Tool calls, tool results and
/// reasoning are hidden. Null when there is nothing to show.
String? visibleText(Map<String, Object?> m) {
  if (m['role'] == 'tool') return null; // a chat-completions tool result
  final c = m['content'];
  if (c is String) return c;
  if (c is! List) return null;
  final text = [
    for (final b in c.cast<Map<String, Object?>>())
      if (b['type'] == 'text' || b['type'] == 'output_text') b['text'] as String,
  ].join('\n\n').trim();
  return text.isEmpty ? null : text;
}

/// Chat with Claude about past rides.
class CoachScreen extends ConsumerStatefulWidget {
  const CoachScreen({super.key});

  @override
  ConsumerState<CoachScreen> createState() => _CoachScreenState();
}

class _CoachScreenState extends ConsumerState<CoachScreen> {
  final _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _input.text;
    _input.clear();
    if (!await ref.read(coachProvider.notifier).send(text)) {
      _input.text = text; // keep what the rider typed to retry
    }
  }

  @override
  Widget build(BuildContext context) {
    final vendor = ref.watch(coachVendorProvider);
    final cred = switch (vendor) {
      CoachVendor.claude => ref.watch(apiKeyProvider),
      CoachVendor.openrouter => ref.watch(openRouterKeyProvider),
      CoachVendor.chatgpt => ref.watch(chatGptSessionProvider),
    };
    final s = ref.watch(coachProvider);
    final theme = Theme.of(context);
    void openUsage() => ref.read(urlOpenerProvider)(Uri.parse(manageUsageUrl));

    if (cred.isLoading) return const Center(child: CircularProgressIndicator());
    final session = vendor == CoachVendor.chatgpt ? cred.value as ChatGptSession? : null;
    final ready = vendor == CoachVendor.chatgpt ? session?.planUsage == true : cred.value != null;
    if (!ready) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(
                switch (vendor) {
                  CoachVendor.claude => 'The coach uses your own Anthropic API key, '
                      'paid from API credit (not a Claude.ai subscription).',
                  CoachVendor.chatgpt when session != null =>
                    'You signed in without letting the app use your ChatGPT plan.',
                  CoachVendor.chatgpt => 'The coach can use a paid ChatGPT plan '
                      '(Go, Plus, Pro or Business). The free plan is not supported.',
                  CoachVendor.openrouter => 'The coach can use an OpenRouter account, '
                      'including its free models.',
                },
                textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () =>
                  ref.read(pageProvider.notifier).state = AppPage.preferences,
              child: Text(switch (vendor) {
                CoachVendor.claude => 'Add a key in Preferences',
                CoachVendor.chatgpt => 'Continue with ChatGPT in Preferences',
                CoachVendor.openrouter => 'Connect OpenRouter in Preferences',
              }),
            ),
          ]),
        ),
      );
    }

    final shown = [
      for (final m in s.messages)
        if (visibleText(m) case final t?) (m['role'] == 'user', t),
    ];

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: Column(children: [
          Expanded(
            child: shown.isEmpty && !s.busy
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'Ask about your rides, e.g. "How did my training go this month?"',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  )
                : ListView(
                    reverse: true, // newest at the bottom, kept in view
                    padding: const EdgeInsets.all(16),
                    children: [
                      if (s.busy)
                        const Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: EdgeInsets.all(8),
                            child: SizedBox.square(
                                dimension: 20,
                                child: CircularProgressIndicator(strokeWidth: 2)),
                          ),
                        ),
                      for (final (mine, text) in shown.reversed)
                        _Bubble(text: text, mine: mine),
                    ],
                  ),
          ),
          if (s.error != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(children: [
                Expanded(
                  child: Text(s.error!,
                      style: TextStyle(color: theme.colorScheme.error)),
                ),
                if (s.usageLimit)
                  FilledButton(onPressed: openUsage, child: const Text('Manage usage')),
              ]),
            ),
          if (vendor == CoachVendor.chatgpt)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Row(children: [
                Text('Using ChatGPT plan', style: theme.textTheme.bodySmall),
                TextButton(onPressed: openUsage, child: const Text('Manage usage')),
              ]),
            ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              IconButton(
                tooltip: 'New conversation',
                onPressed: s.busy ? null : ref.read(coachProvider.notifier).clear,
                icon: const Icon(Icons.add_comment_outlined),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _input,
                  enabled: !s.busy,
                  minLines: 1,
                  maxLines: 5,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _send(),
                  decoration: const InputDecoration(
                    hintText: 'Ask the coach',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                tooltip: 'Send',
                onPressed: s.busy ? null : _send,
                icon: const Icon(Icons.send),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.text, required this.mine});
  final String text;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 640),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: mine ? cs.primaryContainer : cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: SelectableText(text,
            style: TextStyle(
                color: mine ? cs.onPrimaryContainer : cs.onSurface)),
      ),
    );
  }
}
