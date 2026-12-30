import 'package:flutter/material.dart';

import '../core/controller.dart';
import '../theme/app_theme.dart';
import '../theme/letter_style.dart';
import '../core/profile.dart';
import 'common.dart';
import 'letter_dialog.dart';

/// Home: today's letter, the weekly meter, and the link to share.
class TodayScreen extends StatelessWidget {
  const TodayScreen({
    super.key,
    required this.controller,
    required this.onOpenSettings,
  });

  final AppController controller;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final c = controller;
        final status = c.status;
        return Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                children: [
                  if (c.mailboxRemoved) ...[
                    _RemovedNotice(controller: c),
                    const SizedBox(height: 16),
                  ],
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Verba Amicorum${isDevProfile ? '  ·  DEV' : ''}',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(
                                color: Theme.of(context).colorScheme.primary,
                                fontWeight: FontWeight.w600,
                                shadows: Neon.textGlow(
                                  context,
                                  Theme.of(context).colorScheme.primary,
                                ),
                              ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Check for new letters',
                        onPressed: c.busy ? null : c.refresh,
                        icon: const Icon(Icons.refresh),
                      ),
                      IconButton(
                        tooltip: 'Settings',
                        onPressed: onOpenSettings,
                        icon: const Icon(Icons.settings_outlined),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (status != null && status.paused) ...[
                    Row(
                      children: [
                        Icon(
                          Icons.pause_circle_outline,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Mailbox paused. Nobody can send you letters.',
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                  ],
                  // Today's letter and the week's progress, together.
                  Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _Hero(controller: c),
                          if (status != null) ...[
                            const SizedBox(height: 20),
                            _WeekMeter(
                              capacity: status.capacity,
                              count: status.weekCount,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  const Divider(height: 1),
                  const SizedBox(height: 16),
                  _PastLetters(
                    bg: c.settings.letterBg,
                    custom: c.settings.letterCustomBg,
                    font: c.settings.letterFont,
                    ink: c.settings.inkColor,
                    onOpen: (l) => showLetterDialog(context, c, l),
                    letters: [
                      for (final l in c.letters)
                        if (l.opened && l != c.today) l,
                    ],
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Shown when the server no longer has this mailbox.
class _RemovedNotice extends StatelessWidget {
  const _RemovedNotice({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      color: scheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'This mailbox was removed from the server',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(color: scheme.onErrorContainer),
            ),
            const SizedBox(height: 8),
            Text(
              'It was either unused for 6 months, or the server owner deleted it. Your code no longer '
              'works and no new letters can arrive. The letters you already opened stay on this device. '
              'To keep going, set up a new mailbox with a new invite code.',
              style: TextStyle(color: scheme.onErrorContainer),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: controller.startOver,
              child: const Text('Set up a new mailbox'),
            ),
          ],
        ),
      ),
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
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final status = controller.status;
    final letter = controller.today;

    if (status == null && controller.letters.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Center(
          child: Text(
            controller.busy ? 'Loading…' : 'Could not load your mailbox.',
            style: muted,
          ),
        ),
      );
    }

    if (letter != null) {
      final name = authorOf(letter);
      final bg = controller.settings.letterBg;
      final ink = controller.settings.inkColor;
      final family = controller.settings.letterFont.family;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Tappable(
            onTap: () => showLetterDialog(context, controller, letter),
            child: StyledSurface(
              bg: bg,
              custom: controller.settings.letterCustomBg,
              padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
              child: SizedBox(
                width: double.infinity,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "Today's letter",
                      style: TextStyle(
                        fontFamily: family,
                        fontSize: 15,
                        color: softInk(ink),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      letter.content?.message ??
                          "This letter couldn't be decrypted.",
                      style: TextStyle(
                        fontFamily: family,
                        fontSize: 28,
                        height: 1.25,
                        color: ink,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'from $name',
                      style: TextStyle(
                        fontFamily: family,
                        fontSize: 19,
                        color: softInk(ink),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    }

    final waiting = controller.waiting.length;
    if (waiting > 0) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Row(
          children: [
            Icon(Icons.schedule, size: 40, color: scheme.primary),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Your next letter shows up ${_when(controller.waiting.first.revealDay)}',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    waiting == 1
                        ? 'One is on the way.'
                        : '$waiting are on the way, one each day.',
                    style: muted,
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final link = controller.account?.link;
    return Align(
      alignment: Alignment.topLeft,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('No letter today.', style: muted),
            const SizedBox(height: 4),
            Text(
              'Letters people send this week show up next week, one a day.',
              style: muted,
            ),
            if (link != null) ...[
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                onPressed: () => copyText(context, link, 'Link copied'),
                icon: const Icon(Icons.link),
                label: const Text('Share link'),
              ),
            ],
          ],
        ),
      ),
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
    final color = theme.colorScheme.primary;
    final left = capacity - count;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'This week',
          style: theme.textTheme.labelLarge?.copyWith(color: color),
        ),
        const SizedBox(height: 4),
        // The filled part glows (with Neon); the track around it does not.
        SizedBox(
          height: 8,
          child: Stack(
            children: [
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              if (count > 0 && capacity > 0)
                Positioned.fill(
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: (count / capacity).clamp(0.0, 1.0),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: BorderRadius.circular(4),
                        boxShadow: Neon.boxGlow(context, color, strength: 0.6),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Text(
          full
              ? '$count of $capacity letters · mailbox full until Monday'
              : '$count of $capacity letters · $left ${left == 1 ? 'spot' : 'spots'} left',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// "tomorrow", or the weekday when the next letter is further off.
String _when(int revealDay) {
  final diff = revealDay - dayIndexOf(DateTime.now());
  if (diff <= 1) return 'tomorrow';
  const days = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
  return 'on ${days[dateOfDay(revealDay).weekday - 1]}';
}

/// A tap target that keeps the pointer cursor and does not change how its child looks.
class _Tappable extends StatelessWidget {
  const _Tappable({required this.onTap, required this.child});

  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: child,
    ),
  );
}

/// Every earlier letter, newest first, all drawn the same way.
class _PastLetters extends StatelessWidget {
  const _PastLetters({
    required this.letters,
    required this.bg,
    required this.custom,
    required this.font,
    required this.ink,
    required this.onOpen,
  });

  final void Function(Letter) onOpen;
  final List<Letter> letters;
  final LetterBg bg;
  final CustomBg? custom;
  final LetterFont font;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final sorted = [...letters]
      ..sort((a, b) => b.openedAt!.compareTo(a.openedAt!));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Past letters',
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.primary,
            shadows: Neon.textGlow(context, theme.colorScheme.primary),
          ),
        ),
        const SizedBox(height: 8),
        if (sorted.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'Nothing here yet.',
              style: theme.textTheme.bodyMedium?.copyWith(color: muted),
            ),
          ),
        for (final l in sorted)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: SizedBox(
              height: 74,
              child: _Tappable(
                onTap: () => onOpen(l),
                child: StyledSurface(
                  bg: bg,
                  custom: custom,
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: SizedBox(
                    width: double.infinity,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l.content?.message ?? "Couldn't be decrypted",
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: font.family,
                            fontSize: 20,
                            height: 1.2,
                            color: ink,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${authorOf(l)} · ${dayLabel(l.openedAt!)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: font.family,
                            fontSize: 14,
                            color: softInk(ink),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The sender's name, or "Anonymous" when they left none.
String authorOf(Letter l) {
  final n = (l.content?.name ?? '').trim();
  return n.isEmpty ? 'Anonymous' : n;
}

/// The bottom bar of a screen: shows [UpdateBanner] when a new version is out, otherwise nothing.
class UpdateBar extends StatelessWidget {
  const UpdateBar({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => controller.update == null
        ? const SizedBox.shrink()
        : SafeArea(
            // heightFactor keeps the bar as tall as the banner instead of filling the window.
            child: Align(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: UpdateBanner(controller: controller),
                ),
              ),
            ),
          ),
  );
}

/// "A new version is available", shown along the bottom of the app.
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = controller;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Row(
          children: [
            Icon(Icons.system_update_alt, color: theme.colorScheme.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                c.update!.apkUrl != null
                    ? 'Version ${c.update!.version} is available. Get it from GitHub or Obtainium.'
                    : 'Version ${c.update!.version} is available. Your letters and settings are kept.',
                style: theme.textTheme.bodyMedium,
              ),
            ),
            const SizedBox(width: 8),
            if (c.update!.apkUrl == null)
              FilledButton(
                onPressed: c.updating ? null : c.installUpdate,
                child: Text(c.updating ? 'Updating…' : 'Update now'),
              ),
          ],
        ),
      ),
    );
  }
}
