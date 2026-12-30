// A letter shown in full, with buttons to copy its text or its picture.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/controller.dart';
import '../core/widget_sync.dart';
import 'common.dart';
import 'today_screen.dart' show authorOf;

/// Every letter picture has this size, whatever the letter says.
const _pictureWidth = 1200, _pictureHeight = 800;

Future<void> showLetterDialog(
  BuildContext context,
  AppController c,
  Letter letter,
) => showDialog<void>(
  context: context,
  builder: (_) => _LetterDialog(controller: c, letter: letter),
);

class _LetterDialog extends StatefulWidget {
  const _LetterDialog({required this.controller, required this.letter});

  final AppController controller;
  final Letter letter;

  @override
  State<_LetterDialog> createState() => _LetterDialogState();
}

class _LetterDialogState extends State<_LetterDialog> {
  AppController get controller => widget.controller;
  Letter get letter => widget.letter;

  /// What is shown is the picture itself, so the preview is exactly what gets copied.
  late final Future<List<int>> _png = _render();

  String get _message =>
      letter.content?.message ?? "This letter couldn't be decrypted.";

  Future<void> _copyText(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: _message));
    if (context.mounted) snack(context, 'Text copied');
  }

  /// The same size for every letter: the text is made as large as fits.
  Future<List<int>> _render() async {
    final s = controller.settings;
    final look = WidgetLook(
      font: s.letterFont,
      bg: s.letterBg,
      custom: s.letterCustomBg,
      transparent: false,
      lightText: true,
      textScale: 1.5,
      showName: true,
      ink: s.inkColor,
      grayscale: s.style.colourless,
    );
    final date = letter.openedAt == null
        ? ''
        : ' · ${dayLabel(letter.openedAt!)}';
    return renderWidgetPng(
      look: look,
      message: _message,
      name: authorOf(letter),
      footer: 'from ${authorOf(letter)}$date',
      watermark: true,
      width: _pictureWidth,
      height: _pictureHeight,
      density: 3,
    );
  }

  Future<File> _picture() async {
    final png = await _png;
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/letter.png');
    await f.writeAsBytes(png, flush: true);
    return f;
  }

  Future<void> _copyPicture(BuildContext context) async {
    try {
      final f = await _picture();
      if (Platform.isAndroid || Platform.isIOS) {
        // There is no picture clipboard on phones: the share sheet has Copy, Save and the apps.
        await SharePlus.instance.share(ShareParams(files: [XFile(f.path)]));
        return;
      }
      for (final cmd in const [
        ['wl-copy', '--type', 'image/png'],
        ['xclip', '-selection', 'clipboard', '-t', 'image/png', '-i'],
      ]) {
        try {
          final p = await Process.start(cmd.first, [...cmd.skip(1)]);
          await f.openRead().pipe(p.stdin);
          if (await p.exitCode == 0) {
            if (context.mounted) snack(context, 'Picture copied');
            return;
          }
        } on Object {
          // That tool is not installed; try the next.
        }
      }
      // No clipboard tool: keep the picture as a file instead.
      final dl = await getDownloadsDirectory();
      if (dl != null) {
        final out = await f.copy('${dl.path}/verba-amicorum-letter.png');
        if (context.mounted) snack(context, 'Saved to ${out.path}');
      }
    } on Object {
      if (context.mounted) snack(context, 'Could not make the picture.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final phone = Platform.isAndroid || Platform.isIOS;
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      backgroundColor: Colors.transparent,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: _pictureWidth / _pictureHeight,
              child: FutureBuilder<List<int>>(
                future: _png,
                builder: (context, snap) => snap.hasData
                    ? Image.memory(
                        Uint8List.fromList(snap.data!),
                        fit: BoxFit.fill,
                        filterQuality: FilterQuality.medium,
                      )
                    : const Center(child: CircularProgressIndicator()),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: () => _copyText(context),
                  icon: const Icon(Icons.copy),
                  label: const Text('Copy text'),
                ),
                FilledButton.tonalIcon(
                  onPressed: () => _copyPicture(context),
                  icon: Icon(phone ? Icons.ios_share : Icons.image_outlined),
                  label: Text(phone ? 'Share picture' : 'Copy picture'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Close'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
