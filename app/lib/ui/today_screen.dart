import 'package:flutter/material.dart';

import '../core/controller.dart';
import '../theme/app_theme.dart';
import 'common.dart';

/// Home: today's letter, the weekly meter, and the link to share.
class TodayScreen extends StatelessWidget {
  const TodayScreen({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final c = controller;
        final status = c.status;
        final canOpen = status != null && !status.openedToday && status.pending > 0;
        return Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          dayLabel(DateTime.now()),
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            color: Theme.of(context).colorScheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Check for new letters',
                        onPressed: c.busy ? null : c.refresh,
                        icon: const Icon(Icons.refresh),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _Hero(controller: c),
                  const SizedBox(height: 24),
                  if (status != null && status.paused) ...[
                    Row(
                      children: [
                        Icon(Icons.pause_circle_outline, color: Theme.of(context).colorScheme.onSurfaceVariant),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Mailbox paused. Nobody can send you letters.',
                            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (status != null) _WeekMeter(capacity: status.capacity, count: status.weekCount),
                  const SizedBox(height: 24),
                  _LinkCard(code: c.account!.code, link: c.account!.link, site: c.account!.serverUrl),
                ],
              ),
            ),
            if (canOpen)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: c.busy ? null : c.openToday,
                    icon: const Icon(Icons.drafts_outlined),
                    label: const Text("Open today's letter"),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant);
    final status = controller.status;
    final letter = controller.today;

    if (status == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Center(child: Text(controller.busy ? 'Loading…' : 'Could not load your mailbox.', style: muted)),
      );
    }

    if (letter != null) {
      final name = letter.content?.name ?? '';
      final more = status.pending;
      return Card(
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(
                letter.content?.message ?? "This letter couldn't be decrypted.",
                style: theme.textTheme.headlineSmall,
              ),
              if (name.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text('from $name', style: theme.textTheme.titleMedium?.copyWith(color: scheme.primary)),
              ],
              const SizedBox(height: 16),
              Text(
                more > 0
                    ? '$more more waiting. The next one opens tomorrow.'
                    : 'No more waiting. Check back tomorrow.',
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      );
    }

    if (status.pending > 0) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(
          children: [
            Text(
              '${status.pending}',
              style: theme.textTheme.displayMedium?.copyWith(
                fontWeight: FontWeight.w500,
                color: scheme.primary,
                fontFeatures: const [FontFeature.tabularFigures()],
                shadows: Neon.textGlow(context, scheme.primary),
              ),
            ),
            Text(status.pending == 1 ? 'letter waiting' : 'letters waiting', style: muted),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32),
      child: Center(child: Text('No letters waiting. Share your link below.', style: muted)),
    );
  }
}

class _WeekMeter extends StatelessWidget {
  const _WeekMeter({required this.capacity, required this.count});

  final int capacity;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final full = count >= capacity;
    final color = full ? overLimitColor : theme.colorScheme.primary;
    final left = capacity - count;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('This week', style: theme.textTheme.labelLarge?.copyWith(color: color)),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: capacity == 0 ? 0 : count / capacity,
            minHeight: 8,
            color: color,
            backgroundColor: theme.colorScheme.surfaceContainerHighest,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          full
              ? '$count of $capacity letters · mailbox full until Monday'
              : '$count of $capacity letters · $left ${left == 1 ? 'spot' : 'spots'} left',
          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

class _LinkCard extends StatelessWidget {
  const _LinkCard({required this.code, required this.link, required this.site});

  final String code;
  final String link;
  final String site;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Your code', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            SelectableText(
              code,
              style: theme.textTheme.headlineSmall?.copyWith(
                color: theme.colorScheme.primary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 4),
            Text('People type it at $site, or open your link.', style: muted),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: () => copyText(context, code, 'Code copied'),
                  icon: const Icon(Icons.copy),
                  label: const Text('Copy code'),
                ),
                OutlinedButton.icon(
                  onPressed: () => copyText(context, link, 'Link copied'),
                  icon: const Icon(Icons.link),
                  label: const Text('Copy link'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
