import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/controller.dart';
import '../core/storage.dart';
import '../core/version.dart';
import '../theme/app_theme.dart';
import '../theme/letter_style.dart';
import 'common.dart';
import 'custom_bg.dart';
import 'expandable_wrap.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  AppController get c => widget.controller;

  Future<void> _import() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'CSV', extensions: ['csv']),
      ],
    );
    if (file == null) return;
    final message = await c.importCsv(await file.readAsString());
    if (mounted) snack(context, message);
  }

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
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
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
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Make new code'),
          ),
        ],
      ),
    );
    if (yes == true) await c.rotateLink();
  }

  Future<void> _clearLetters() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Delete letters from this device?'),
        content: const Text(
          'Every letter on this device is deleted, opened or not. Your mailbox, code '
          'and settings stay. Other devices and the server are not touched, and letters '
          'the server still holds are not downloaded to this device again. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (yes == true) await c.clearLettersOnDevice();
  }

  Future<void> _forget() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Forget mailbox?'),
        content: const Text(
          'This removes the mailbox, its key and every letter you already opened '
          'from this device. Letters not yet opened stay on the server and can '
          'be read again if you restore with the backup key. Copy the backup key first.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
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
    if (yes == true) {
      // Back to the first screen; the Settings page would otherwise stay open, empty, on top of it.
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
      await c.forgetDevice();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final s = c.settings;
        final scheme = Theme.of(context).colorScheme;
        final a = c.account!;
        final theme = Theme.of(context);
        final muted = theme.textTheme.bodySmall?.copyWith(
          color: scheme.onSurfaceVariant,
        );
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
                ButtonSegment(
                  value: AppearanceMode.light,
                  icon: Icon(Icons.light_mode_outlined),
                  label: Text('Light'),
                ),
                ButtonSegment(
                  value: AppearanceMode.dark,
                  icon: Icon(Icons.dark_mode_outlined),
                  label: Text('Dark'),
                ),
                ButtonSegment(
                  value: AppearanceMode.black,
                  icon: Icon(Icons.contrast),
                  label: Text('Black'),
                ),
              ],
              selected: {s.appearance},
              onSelectionChanged: (v) =>
                  c.updateSettings(s.copyWith(appearance: v.first)),
            ),
            const SizedBox(height: 16),
            const SettingsSubheading('Style'),
            const SizedBox(height: 8),
            // Icons only where there is room for them (not in a tiny desktop window).
            LayoutBuilder(
              builder: (context, box) {
                final icons = box.maxWidth >= 300;
                Widget? icon(IconData i) => icons ? Icon(i) : null;
                return SegmentedButton<AppStyle>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: AppStyle.flat,
                      icon: icon(Icons.square_outlined),
                      label: const Text('Flat'),
                    ),
                    ButtonSegment(
                      value: AppStyle.neon,
                      icon: icon(Icons.auto_awesome_outlined),
                      label: const Text('Neon'),
                    ),
                    ButtonSegment(
                      value: AppStyle.grayscale,
                      icon: icon(Icons.gradient),
                      label: const Text('Grayscale'),
                    ),
                  ],
                  selected: {s.style},
                  onSelectionChanged: (v) =>
                      c.updateSettings(s.copyWith(style: v.first)),
                );
              },
            ),
            const SizedBox(height: 16),
            ExpandableWrap(
              label: 'Accent color',
              // Same look as the Appearance and Style subheadings.
              labelStyle: theme.textTheme.titleSmall?.copyWith(
                fontStyle: FontStyle.italic,
                color: scheme.onSurfaceVariant,
              ),
              itemExtent: 56,
              selectedIndex: AccentPalette.values.indexOf(s.accent),
              children: [
                for (final p in AccentPalette.values)
                  _AccentSwatch(
                    palette: p,
                    selected: p == s.accent,
                    onTap: () {
                      if (p != s.accent) HapticFeedback.selectionClick();
                      c.updateSettings(s.copyWith(accent: p));
                    },
                  ),
              ],
            ),
            if (s.style.colourless)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Accent colors have no effect with Grayscale. Your choice is kept for Flat and Neon.',
                  style: muted,
                ),
              ),
            const SizedBox(height: 24),
            const SettingsHeading('Letters'),
            const SizedBox(height: 12),
            ExpandableWrap(
              label: 'Font',
              labelStyle: theme.textTheme.titleSmall?.copyWith(
                fontStyle: FontStyle.italic,
                color: scheme.onSurfaceVariant,
              ),
              itemExtent: 172,
              selectedIndex: LetterFont.values.indexOf(s.letterFont),
              children: [
                for (final f in LetterFont.values)
                  StylePill(
                    label: f.label,
                    fontFamily: f.family,
                    bg: s.letterBg,
                    selected: f == s.letterFont,
                    onTap: () => c.updateSettings(s.copyWith(letterFont: f)),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            ExpandableWrap(
              label: 'Background',
              labelStyle: theme.textTheme.titleSmall?.copyWith(
                fontStyle: FontStyle.italic,
                color: scheme.onSurfaceVariant,
              ),
              itemExtent: 172,
              selectedIndex: backgroundIndex(c, s.letterBg, s.letterCustom),
              children: backgroundPills(
                context: context,
                c: c,
                builtin: s.letterBg,
                custom: s.letterCustom,
                forWidget: false,
                onBuiltin: (b) =>
                    c.updateSettings(s.copyWith(letterBg: b, letterCustom: '')),
                onCustom: (b) =>
                    c.updateSettings(s.copyWith(letterCustom: b.id)),
              ),
            ),
            const SizedBox(height: 16),
            const SettingsSubheading('Font color'),
            const SizedBox(height: 8),
            SegmentedButton<LetterInk>(
              showSelectedIcon: false,
              segments: [
                for (final k in LetterInk.values)
                  ButtonSegment(value: k, label: Text(k.label)),
              ],
              selected: {s.letterInk},
              onSelectionChanged: (v) =>
                  c.updateSettings(s.copyWith(letterInk: v.first)),
            ),
            const SizedBox(height: 24),
            if (defaultTargetPlatform == TargetPlatform.android) ...[
              const SettingsHeading('Widget'),
              const SizedBox(height: 4),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Show who it is from'),
                value: s.widgetShowName,
                onChanged: (v) =>
                    c.updateSettings(s.copyWith(widgetShowName: v)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Same look as in-app'),
                value: s.widgetSameLook,
                onChanged: (v) =>
                    c.updateSettings(s.copyWith(widgetSameLook: v)),
              ),
              if (!s.widgetSameLook) ...[
                ExpandableWrap(
                  label: 'Widget font',
                  labelStyle: theme.textTheme.titleSmall?.copyWith(
                    fontStyle: FontStyle.italic,
                    color: scheme.onSurfaceVariant,
                  ),
                  itemExtent: 172,
                  selectedIndex: LetterFont.values.indexOf(s.widgetFont),
                  children: [
                    for (final f in LetterFont.values)
                      StylePill(
                        label: f.label,
                        fontFamily: f.family,
                        bg: s.widgetBg,
                        selected: f == s.widgetFont,
                        onTap: () =>
                            c.updateSettings(s.copyWith(widgetFont: f)),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                ExpandableWrap(
                  label: 'Widget background',
                  labelStyle: theme.textTheme.titleSmall?.copyWith(
                    fontStyle: FontStyle.italic,
                    color: scheme.onSurfaceVariant,
                  ),
                  itemExtent: 172,
                  selectedIndex: backgroundIndex(c, s.widgetBg, s.widgetCustom),
                  children: backgroundPills(
                    context: context,
                    c: c,
                    builtin: s.widgetBg,
                    custom: s.widgetCustom,
                    forWidget: true,
                    onBuiltin: (b) => c.updateSettings(
                      s.copyWith(widgetBg: b, widgetCustom: ''),
                    ),
                    onCustom: (b) =>
                        c.updateSettings(s.copyWith(widgetCustom: b.id)),
                  ),
                ),
                const SizedBox(height: 8),
                const SettingsSubheading('Widget font color'),
                const SizedBox(height: 8),
                SegmentedButton<LetterInk>(
                  showSelectedIcon: false,
                  segments: [
                    for (final k in LetterInk.values)
                      ButtonSegment(value: k, label: Text(k.label)),
                  ],
                  selected: {s.widgetInk},
                  onSelectionChanged: (v) =>
                      c.updateSettings(s.copyWith(widgetInk: v.first)),
                ),
                const SizedBox(height: 8),
              ],
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Transparent background'),
                value: s.widgetTransparent,
                onChanged: (v) =>
                    c.updateSettings(s.copyWith(widgetTransparent: v)),
              ),
              if (s.widgetTransparent) ...[
                const SettingsSubheading('Text color'),
                const SizedBox(height: 8),
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: true, label: Text('Light')),
                    ButtonSegment(value: false, label: Text('Dark')),
                  ],
                  selected: {s.widgetLightText},
                  onSelectionChanged: (v) =>
                      c.updateSettings(s.copyWith(widgetLightText: v.first)),
                ),
                const SizedBox(height: 12),
              ],
              const SettingsSubheading('Text size'),
              const SizedBox(height: 8),
              SegmentedButton<WidgetTextSize>(
                showSelectedIcon: false,
                segments: [
                  for (final z in WidgetTextSize.values)
                    ButtonSegment(value: z, label: Text(z.label)),
                ],
                selected: {s.widgetTextSize},
                onSelectionChanged: (v) =>
                    c.updateSettings(s.copyWith(widgetTextSize: v.first)),
              ),
              const SizedBox(height: 16),
            ],
            const SettingsHeading('Mailbox'),
            const SizedBox(height: 12),
            _CodeCard(code: a.code, link: a.link, site: a.serverUrl),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.pause_circle_outline),
              title: const Text('Pause mailbox'),
              subtitle: const Text(
                'Nobody can send you letters while it is on.',
              ),
              value: c.status?.paused ?? false,
              onChanged: c.busy || c.status == null ? null : c.setPaused,
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.link),
              title: const Text('New code and link'),
              subtitle: const Text(
                'Use this if they got out. Letters are kept.',
              ),
              trailing: const Icon(Icons.chevron_right),
              enabled: !c.busy,
              onTap: _newLink,
            ),
            const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.priority_high),
              title: Text('Unused mailboxes are deleted'),
              subtitle: Text(
                'A mailbox that is not opened for 6 months is deleted.',
              ),
            ),
            const SizedBox(height: 16),
            const SettingsHeading('Backup and data'),
            const SizedBox(height: 4),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.key),
              title: const Text('Backup key'),
              subtitle: const Text(
                'Restores this mailbox on another device. Keep it private.',
              ),
              trailing: const Icon(Icons.copy),
              onTap: () =>
                  copyText(context, a.backupCode(), 'Backup key copied'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.file_download_outlined),
              title: const Text('Export to CSV'),
              subtitle: const Text('Saves your letters and settings.'),
              onTap: () async {
                final path = await c.exportCsv();
                if (path != null && context.mounted) {
                  snack(context, 'Saved to $path');
                }
              },
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.file_upload_outlined),
              title: const Text('Import from CSV'),
              subtitle: const Text('Adds letters from an export.'),
              enabled: !c.busy,
              onTap: _import,
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              iconColor: scheme.error,
              textColor: scheme.error,
              leading: const Icon(Icons.delete_sweep_outlined),
              title: const Text('Delete letters on this device'),
              subtitle: const Text('Keeps the mailbox and your settings.'),
              onTap: _clearLetters,
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              iconColor: scheme.error,
              textColor: scheme.error,
              leading: const Icon(Icons.restart_alt),
              title: const Text('Reset mailbox'),
              subtitle: const Text(
                'Deletes all letters and gives you a new code.',
              ),
              enabled: !c.busy,
              onTap: _reset,
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              iconColor: scheme.error,
              textColor: scheme.error,
              leading: const Icon(Icons.delete_outline),
              title: const Text('Forget mailbox'),
              subtitle: const Text('Removes it from this device.'),
              onTap: _forget,
            ),
            const SizedBox(height: 16),
            if (!(c.updater?.android ?? false)) ...[
              const SettingsHeading('Updates'),
              const SizedBox(height: 4),
              if (c.update != null)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.system_update_alt),
                  title: Text('Update to ${c.update!.version}'),
                  subtitle: const Text(
                    'Downloads, checks and installs it, then restarts. Your data is kept.',
                  ),
                  enabled: !c.updating,
                  onTap: c.installUpdate,
                )
              else
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.system_update_alt),
                  title: const Text('Check for updates now'),
                  subtitle: Text(
                    c.updater?.canSelfUpdate ?? false
                        ? 'You have version $appVersion. The app also checks when it starts.'
                        : 'Only a copy made by the install script can update itself.',
                  ),
                  enabled: c.updater?.canSelfUpdate ?? false,
                  onTap: () => c.checkForUpdate(),
                ),
              const SizedBox(height: 16),
            ],
            const Divider(),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.info_outline),
              title: const Text('Verba Amicorum'),
              subtitle: const Text('Version $appVersion'),
            ),
          ],
        );
      },
    );
  }
}

/// 48 px accent circle with its name underneath.
class _AccentSwatch extends StatelessWidget {
  const _AccentSwatch({
    required this.palette,
    required this.selected,
    required this.onTap,
  });

  final AccentPalette palette;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Color(palette.seed);
    return Semantics(
      button: true,
      selected: selected,
      label: '${palette.label} accent',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: SizedBox(
          width: 56,
          child: Column(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOut,
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: c,
                  shape: BoxShape.circle,
                  border: selected
                      ? Border.all(color: theme.colorScheme.onSurface, width: 3)
                      : null,
                ),
                child: selected ? Icon(Icons.check, color: onColor(c)) : null,
              ),
              const SizedBox(height: 4),
              Text(
                palette.label,
                style: theme.textTheme.labelSmall,
                maxLines: 1,
                overflow: TextOverflow.fade,
                softWrap: false,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CodeCard extends StatelessWidget {
  const _CodeCard({required this.code, required this.link, required this.site});

  final String code;
  final String link;
  final String site;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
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
