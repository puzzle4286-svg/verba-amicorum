import 'package:flutter/material.dart';

import '../core/controller.dart';
import '../theme/app_theme.dart';
import 'common.dart';

const appVersion = '0.1.0';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _accentOpen = false;

  AppController get c => widget.controller;

  Future<void> _reset() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Reset your mailbox?'),
        content: const Text(
          'This deletes every letter: the ones waiting and the ones you already '
          'opened. It cannot be undone. You get a new code and link, and the old '
          'ones stop working. Your invite is not used up.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete all letters'),
          ),
        ],
      ),
    );
    if (yes == true) await c.resetMailbox();
  }

  Future<void> _newLink() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Make a new code and link?'),
        content: const Text(
          'Your current code and link stop working right away, so anyone who has '
          'them can no longer write to you. Letters you already received are kept. '
          'Use this if your code ends up somewhere it should not be.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Make new code')),
        ],
      ),
    );
    if (yes == true) await c.rotateLink();
  }

  Future<void> _forget() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Forget this mailbox?'),
        content: const Text(
          'This removes the mailbox, its key and every letter you already opened '
          'from this device. Letters not yet opened stay on the server and can '
          'be read again if you restore with the backup key. Copy the backup key first.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Forget'),
          ),
        ],
      ),
    );
    if (yes == true) await c.forgetDevice();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final s = c.settings;
        final scheme = Theme.of(context).colorScheme;
        final a = c.account!;
        return ListView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          children: [
            const SettingsHeading('Theme'),
            const SizedBox(height: 12),
            const SettingsSubheading('Appearance'),
            const SizedBox(height: 8),
            SegmentedButton<AppearanceMode>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: AppearanceMode.light, label: Text('Light')),
                ButtonSegment(value: AppearanceMode.dark, label: Text('Dark')),
                ButtonSegment(value: AppearanceMode.black, label: Text('Black')),
              ],
              selected: {s.appearance},
              onSelectionChanged: (v) => c.updateSettings(s.copyWith(appearance: v.first)),
            ),
            const SizedBox(height: 16),
            const SettingsSubheading('Style'),
            const SizedBox(height: 8),
            SegmentedButton<AppStyle>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: AppStyle.flat, label: Text('Flat')),
                ButtonSegment(value: AppStyle.neon, label: Text('Neon')),
                ButtonSegment(value: AppStyle.grayscale, label: Text('Grayscale')),
              ],
              selected: {s.style},
              onSelectionChanged: (v) => c.updateSettings(s.copyWith(style: v.first)),
            ),
            const SizedBox(height: 16),
            Semantics(
              button: true,
              expanded: _accentOpen,
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => setState(() => _accentOpen = !_accentOpen),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      Text('Accent', style: Theme.of(context).textTheme.labelLarge),
                      const SizedBox(width: 4),
                      AnimatedRotation(
                        turns: _accentOpen ? 0.25 : 0,
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOut,
                        child: const Icon(Icons.chevron_right),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (s.style.colourless)
              Text(
                'Accent colors have no effect with Grayscale. Your choice is kept for Flat and Neon.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            const SizedBox(height: 8),
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut,
              alignment: Alignment.topCenter,
              child: Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final p in _accentOpen
                      ? AccentPalette.values
                      : [s.accent])
                    _AccentSwatch(
                      palette: p,
                      selected: p == s.accent,
                      onTap: () => c.updateSettings(s.copyWith(accent: p)),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            const SettingsHeading('Mailbox'),
            const SizedBox(height: 12),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Your code'),
              subtitle: Text(a.code),
              trailing: IconButton(
                tooltip: 'Copy code',
                icon: const Icon(Icons.copy),
                onPressed: () => copyText(context, a.code, 'Code copied'),
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Your link'),
              subtitle: Text(a.link),
              trailing: IconButton(
                tooltip: 'Copy link',
                icon: const Icon(Icons.copy),
                onPressed: () => copyText(context, a.link, 'Link copied'),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Pause mailbox'),
              subtitle: const Text('Nobody can send you letters until you turn this off.'),
              value: c.status?.paused ?? false,
              onChanged: c.busy || c.status == null ? null : c.setPaused,
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('New code and link'),
              subtitle: const Text('Replace them if they got out. Your letters are kept.'),
              trailing: IconButton(
                tooltip: 'Make a new code and link',
                icon: const Icon(Icons.link),
                onPressed: c.busy ? null : _newLink,
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Backup key'),
              subtitle: const Text(
                'Brings your mailbox back on a new device. Letters you already opened '
                'are saved on this device only, so they are not in it. Keep it private.',
              ),
              trailing: IconButton(
                tooltip: 'Copy backup key',
                icon: const Icon(Icons.key),
                onPressed: () => copyText(context, a.backupCode(), 'Backup key copied'),
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: scheme.error),
                onPressed: c.busy ? null : _reset,
                icon: const Icon(Icons.restart_alt),
                label: const Text('Reset mailbox and delete all letters'),
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: scheme.error),
                onPressed: _forget,
                icon: const Icon(Icons.delete_outline),
                label: const Text('Forget this mailbox'),
              ),
            ),
            const SizedBox(height: 32),
            const Divider(),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.info_outline),
              title: const Text('Postbox'),
              subtitle: const Text(
                'Version $appVersion\nLetters are encrypted before they leave the sender. '
                'The server deletes each one once this device has saved it.',
              ),
            ),
          ],
        );
      },
    );
  }
}

class _AccentSwatch extends StatelessWidget {
  const _AccentSwatch({required this.palette, required this.selected, required this.onTap});

  final AccentPalette palette;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = Color(palette.seed);
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: palette.label,
      excludeSemantics: true,
      child: Tooltip(
        message: palette.label,
        child: InkResponse(
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: selected ? Border.all(color: scheme.onSurface, width: 3) : null,
            ),
            child: selected ? Icon(Icons.check, color: onColor(color)) : null,
          ),
        ),
      ),
    );
  }
}
