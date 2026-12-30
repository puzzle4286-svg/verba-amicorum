// Custom letter backgrounds: picking a picture, cropping it to the shape of a letter, and the
// pills in Settings (tap to use, long-press to rename or delete).

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../core/controller.dart';
import '../theme/letter_style.dart';
import 'common.dart';

const customBgNotice =
    'Uploaded backgrounds are only shown on this device, not on the website. '
    'The website keeps showing the default paper.';

/// The pills for a Background picker: the built-in ones, the user's own, then "+ Upload".
/// [selectedIndex] (for the ExpandableWrap) comes back through [onIndex].
List<Widget> backgroundPills({
  required BuildContext context,
  required AppController c,
  required LetterBg builtin,
  required String? custom,
  required ValueChanged<LetterBg> onBuiltin,
  required ValueChanged<CustomBg> onCustom,
  required bool forWidget,
}) {
  final customs = c.settings.customBgs;
  return [
    for (final b in LetterBg.values)
      StylePill(
        label: b.label,
        fontFamily: LetterFont.lato.family,
        bg: b,
        selected: custom == null && b == builtin,
        onTap: () => onBuiltin(b),
      ),
    for (final b in customs)
      StylePill(
        label: b.name,
        fontFamily: LetterFont.lato.family,
        bg: builtin,
        custom: b,
        selected: custom == b.id,
        onTap: () => onCustom(b),
        onLongPress: () => showCustomBgMenu(context, c, b),
      ),
    StylePill(
      label: '+ Upload',
      fontFamily: LetterFont.lato.family,
      bg: builtin,
      neutral: true,
      selected: false,
      onTap: () => uploadBackground(context, c, forWidget: forWidget),
    ),
  ];
}

/// Index of the selected pill in [backgroundPills].
int backgroundIndex(AppController c, LetterBg builtin, String? custom) {
  if (custom != null) {
    final i = c.settings.customBgs.indexWhere((b) => b.id == custom);
    if (i >= 0) return LetterBg.values.length + i;
  }
  return LetterBg.values.indexOf(builtin);
}

Future<void> uploadBackground(
  BuildContext context,
  AppController c, {
  required bool forWidget,
}) async {
  final file = await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: 'Pictures',
        extensions: ['png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp'],
        mimeTypes: ['image/*'],
        uniformTypeIdentifiers: ['public.image'],
      ),
    ],
  );
  if (file == null || !context.mounted) return;
  final Uint8List bytes;
  try {
    bytes = await file.readAsBytes();
  } on Object {
    if (context.mounted) snack(context, 'Could not read that file.');
    return;
  }
  if (!context.mounted) return;
  final base = file.name.replaceFirst(RegExp(r'\.[^.]*$'), '');
  final result = await showDialog<_Cropped>(
    context: context,
    builder: (_) =>
        _CropDialog(bytes: bytes, name: base.isEmpty ? 'Custom' : base),
  );
  if (result == null) return;
  await c.addCustomBg(
    result.name,
    result.png,
    light: result.light,
    forWidget: forWidget,
  );
}

Future<void> showCustomBgMenu(
  BuildContext context,
  AppController c,
  CustomBg bg,
) async {
  final action = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              bg.name,
              style: Theme.of(context).textTheme.titleMedium,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: const Text('Rename'),
            onTap: () => Navigator.pop(context, 'rename'),
          ),
          ListTile(
            leading: Icon(
              Icons.delete_outline,
              color: Theme.of(context).colorScheme.error,
            ),
            title: Text(
              'Delete',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            onTap: () => Navigator.pop(context, 'delete'),
          ),
        ],
      ),
    ),
  );
  if (action == null || !context.mounted) return;
  if (action == 'rename') {
    final controller = TextEditingController(text: bg.name);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rename background'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 24,
          textCapitalization: TextCapitalization.sentences,
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name != null) await c.renameCustomBg(bg.id, name);
  } else {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete "${bg.name}"?'),
        content: const Text(
          'The picture is removed from this device. Letters using it switch to the default paper.',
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
    if (yes == true) await c.deleteCustomBg(bg.id);
  }
}

class _Cropped {
  const _Cropped(this.png, this.name, this.light);
  final List<int> png;
  final String name;
  final bool light;
}

/// Lets the user move and zoom the picture inside a frame shaped like a letter, then keeps
/// exactly what the frame shows.
class _CropDialog extends StatefulWidget {
  const _CropDialog({required this.bytes, required this.name});

  final Uint8List bytes;
  final String name;

  @override
  State<_CropDialog> createState() => _CropDialogState();
}

class _CropDialogState extends State<_CropDialog> {
  final _frameKey = GlobalKey();
  final _transform = TransformationController();
  late final TextEditingController _name = TextEditingController(
    text: widget.name.length > 24 ? widget.name.substring(0, 24) : widget.name,
  );
  ui.Image? _image;
  bool _failed = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _decode();
  }

  Future<void> _decode() async {
    try {
      final codec = await ui.instantiateImageCodec(
        widget.bytes,
        targetWidth: 2400,
      );
      final frame = await codec.getNextFrame();
      if (!mounted) return;
      setState(() => _image = frame.image);
    } on Object {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _transform.dispose();
    _name.dispose();
    _image?.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final boundary =
          _frameKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final ratio = BgImages.width / boundary.size.width;
      final out = await boundary.toImage(pixelRatio: ratio);
      final data = await out.toByteData(format: ui.ImageByteFormat.png);
      final light = await BgImages.isDark(out);
      out.dispose();
      if (!mounted) return;
      Navigator.pop(
        context,
        _Cropped(data!.buffer.asUint8List(), _name.text.trim(), light),
      );
    } on Object {
      if (mounted) {
        setState(() => _saving = false);
        snack(context, 'Could not use that picture.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final img = _image;
    return AlertDialog(
      scrollable: true,
      title: const Text('New background'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Move and zoom the picture. The frame is the shape of a letter.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            if (_failed)
              const Text('That file is not a picture this app can open.')
            else if (img == null)
              const SizedBox(
                height: 120,
                child: Center(child: CircularProgressIndicator()),
              )
            else
              LayoutBuilder(
                builder: (context, box) {
                  final fw = box.maxWidth, fh = fw / BgImages.ratio;
                  // The picture just covers the frame; zooming only goes in.
                  final k = _cover(img, fw, fh);
                  final cw = img.width * k, ch = img.height * k;
                  if (_transform.value.isIdentity()) {
                    _transform.value = Matrix4.translationValues(
                      -(cw - fw) / 2,
                      -(ch - fh) / 2,
                      0,
                    );
                  }
                  return ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: RepaintBoundary(
                      key: _frameKey,
                      child: SizedBox(
                        width: fw,
                        height: fh,
                        child: InteractiveViewer(
                          transformationController: _transform,
                          constrained: false,
                          minScale: 1,
                          maxScale: 6,
                          boundaryMargin: EdgeInsets.zero,
                          child: SizedBox(
                            width: cw,
                            height: ch,
                            child: RawImage(
                              image: img,
                              fit: BoxFit.fill,
                              filterQuality: FilterQuality.medium,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              maxLength: 24,
              decoration: const InputDecoration(
                labelText: 'Name',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 4),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.info_outline,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(customBgNotice, style: theme.textTheme.bodySmall),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: img == null || _saving ? null : _save,
          child: const Text('Use this'),
        ),
      ],
    );
  }

  static double _cover(ui.Image i, double fw, double fh) {
    final a = fw / i.width, b = fh / i.height;
    return a > b ? a : b;
  }
}
