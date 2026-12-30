import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'app_theme.dart';

/// Fonts for letter text. Bundled in assets/fonts so they look the same everywhere.
enum LetterFont {
  gentium('Gentium', 'Gentium'),
  libertine('Libertine', 'Libertine'),
  slanted('Slanted', 'LibertineItalic'),
  display('Display', 'LibertineDisplay'),
  biolinum('Biolinum', 'Biolinum'),
  lato('Lato', 'Lato'),
  typewriter('Typewriter', 'Typewriter');

  const LetterFont(this.label, this.family);

  final String label;
  final String family;
}

/// The colour of letter text: the paper's own, always light, always dark, or the accent colour.
enum LetterInk {
  auto('Auto'),
  light('Light'),
  dark('Dark'),
  accent('Accent');

  const LetterInk(this.label);
  final String label;

  /// The text colour on [bg], or on [custom] when that is set. [accent] is the app's accent colour.
  Color on(LetterBg bg, Color accent, {CustomBg? custom}) => switch (this) {
    LetterInk.auto => custom?.ink ?? bg.ink,
    LetterInk.light => const Color(0xFFFAF6EC),
    LetterInk.dark => const Color(0xFF1E1A14),
    LetterInk.accent => accent,
  };
}

/// The softer text colour (sender, dates) that goes with [ink].
Color softInk(Color ink) => ink.withValues(alpha: 0.72);

/// What a letter is written on.
enum LetterBg {
  oldPaper(
    'Old paper',
    Color(0xFFEBDDB8),
    Color(0xFFD8C08E),
    Color(0xFF4A3A22),
  ),
  caramel(
    'Caramel paper',
    Color(0xFFE2AE74),
    Color(0xFFB9763A),
    Color(0xFF3E2410),
  ),
  ocean('Ocean', Color(0xFF1E88B0), Color(0xFF0B3C6B), Color(0xFFF2FBFF)),
  grass('Green grass', Color(0xFF8CCB5E), Color(0xFF2E7A33), Color(0xFF0F2E12)),
  sunset('Sunset', Color(0xFFFFB36B), Color(0xFFC2306B), Color(0xFFFFF6EC)),
  midnight('Midnight', Color(0xFF1A2358), Color(0xFF070A1E), Color(0xFFEAEFFF)),
  blossom('Blossom', Color(0xFFFFDDE6), Color(0xFFF2A6BE), Color(0xFF5A2236)),
  slate('Slate', Color(0xFF3A4048), Color(0xFF22262B), Color(0xFFE9ECEF));

  const LetterBg(this.label, this.top, this.bottom, this.ink);

  final String label;
  final Color top;
  final Color bottom;

  /// Text colour that reads well on this background.
  final Color ink;

  Color get inkSoft => ink.withValues(alpha: 0.72);
}

/// A background the user uploaded. The picture is kept on this device only (see [BgImages]);
/// this is just its name and the text colour that reads well on it.
@immutable
class CustomBg {
  const CustomBg({required this.id, required this.name, required this.light});

  factory CustomBg.fromJson(Map<String, dynamic> j) => CustomBg(
    id: j['id'] as String,
    name: j['name'] as String? ?? 'Custom',
    light: j['light'] as bool? ?? false,
  );

  final String id;
  final String name;

  /// The picture is dark, so the text on it is light.
  final bool light;

  Color get ink => light ? const Color(0xFFF7F4EC) : const Color(0xFF1E1A14);

  CustomBg copyWith({String? name}) =>
      CustomBg(id: id, name: name ?? this.name, light: light);

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'light': light};

  @override
  bool operator ==(Object other) =>
      other is CustomBg &&
      other.id == id &&
      other.name == name &&
      other.light == light;

  @override
  int get hashCode => Object.hash(id, name, light);
}

/// The decoded pictures of the custom backgrounds, by id.
class BgImages {
  BgImages._();

  /// The shape every custom picture is cropped to (width / height): a letter card is wider than
  /// tall, and anything else is cropped to fit by the painter.
  static const double ratio = 3 / 2;
  static const int width = 1200;
  static final Map<String, ui.Image> _images = {};

  static ui.Image? of(String id) => _images[id];

  static Future<void> put(String id, List<int> png) async {
    final codec = await ui.instantiateImageCodec(Uint8List.fromList(png));
    final frame = await codec.getNextFrame();
    _images.remove(id)?.dispose();
    _images[id] = frame.image;
  }

  static void drop(String id) => _images.remove(id)?.dispose();

  /// True when the picture is mostly dark, so light text reads better on it.
  static Future<bool> isDark(ui.Image image) async {
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) return false;
    var sum = 0.0, n = 0;
    final step = math.max(1, data.lengthInBytes ~/ 4 ~/ 4000);
    for (var i = 0; i + 3 < data.lengthInBytes; i += 4 * step) {
      sum +=
          0.299 * data.getUint8(i) +
          0.587 * data.getUint8(i + 1) +
          0.114 * data.getUint8(i + 2);
      n++;
    }
    return n > 0 && sum / n < 140;
  }
}

/// A rounded surface drawn in a [LetterBg] style, or on a [custom] picture.
class StyledSurface extends StatelessWidget {
  const StyledSurface({
    super.key,
    required this.bg,
    required this.child,
    this.custom,
    this.radius = 14,
    this.padding = EdgeInsets.zero,
    this.glow = true,
  });

  /// With the Neon style, glow around the surface in the accent colour.
  final bool glow;

  final LetterBg bg;

  /// When set, this uploaded picture is drawn instead of [bg].
  final CustomBg? custom;
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final paper = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: CustomPaint(
        painter: _BgPainter(bg, custom),
        child: Padding(padding: padding, child: child),
      ),
    );
    if (!glow || !Neon.of(context)) return paper;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: Neon.boxGlowFor(
          Theme.of(context).colorScheme.primary,
          strength: 0.5,
        ),
      ),
      child: paper,
    );
  }
}

class _BgPainter extends CustomPainter {
  _BgPainter(this.bg, [this.custom]);

  final LetterBg bg;
  final CustomBg? custom;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final pic = custom == null ? null : BgImages.of(custom!.id);
    if (custom != null) {
      if (pic != null) {
        // Cover: fills the surface, cropping the sides that do not fit.
        final src = Size(pic.width.toDouble(), pic.height.toDouble());
        final k = math.max(size.width / src.width, size.height / src.height);
        final crop = Size(size.width / k, size.height / k);
        canvas.drawImageRect(
          pic,
          Rect.fromLTWH(
            (src.width - crop.width) / 2,
            (src.height - crop.height) / 2,
            crop.width,
            crop.height,
          ),
          rect,
          Paint()..filterQuality = FilterQuality.medium,
        );
      } else {
        canvas.drawRect(rect, Paint()..color = const Color(0xFF3A4048));
      }
      return;
    }
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [bg.top, bg.bottom],
        ).createShader(rect),
    );
    final r = math.Random(bg.index * 7919 + 13);
    final w = size.width, h = size.height;
    switch (bg) {
      case LetterBg.oldPaper:
      case LetterBg.caramel:
        // Fibres, and darker edges like aged paper.
        final fibre = Paint()
          ..color = bg.ink.withValues(alpha: 0.07)
          ..strokeWidth = 0.8;
        for (var i = 0; i < (w * h / 260).clamp(20, 400); i++) {
          final x = r.nextDouble() * w,
              y = r.nextDouble() * h,
              l = 4 + r.nextDouble() * 10;
          final a = r.nextDouble() * math.pi;
          canvas.drawLine(
            Offset(x, y),
            Offset(x + math.cos(a) * l, y + math.sin(a) * l),
            fibre,
          );
        }
        canvas.drawRect(
          rect,
          Paint()
            ..shader = RadialGradient(
              radius: 1.1,
              colors: [Colors.transparent, bg.ink.withValues(alpha: 0.22)],
              stops: const [0.6, 1],
            ).createShader(rect),
        );
      case LetterBg.ocean:
        for (var k = 0; k < 4; k++) {
          final path = Path();
          final y0 = h * (0.25 + k * 0.22);
          path.moveTo(0, y0);
          for (double x = 0; x <= w; x += 4) {
            path.lineTo(x, y0 + math.sin(x / 22 + k * 1.7) * (3 + k));
          }
          canvas.drawPath(
            path,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.4
              ..color = Colors.white.withValues(alpha: 0.12 + k * 0.03),
          );
        }
      case LetterBg.grass:
        final blade = Paint()
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 1.6;
        for (var i = 0; i < (w / 3).clamp(10, 300); i++) {
          final x = r.nextDouble() * w;
          final len = h * (0.15 + r.nextDouble() * 0.3);
          blade.color = Color.lerp(
            const Color(0xFF1F6B2A),
            const Color(0xFFB4E37A),
            r.nextDouble(),
          )!.withValues(alpha: 0.55);
          canvas.drawLine(
            Offset(x, h),
            Offset(x + (r.nextDouble() - 0.5) * 8, h - len),
            blade,
          );
        }
      case LetterBg.sunset:
        canvas.drawCircle(
          Offset(w * 0.82, h * 0.78),
          math.min(w, h) * 0.5,
          Paint()
            ..shader =
                RadialGradient(
                  colors: [
                    const Color(0xFFFFE08A).withValues(alpha: 0.55),
                    Colors.transparent,
                  ],
                ).createShader(
                  Rect.fromCircle(
                    center: Offset(w * 0.82, h * 0.78),
                    radius: math.min(w, h) * 0.5,
                  ),
                ),
        );
      case LetterBg.midnight:
        final star = Paint();
        for (var i = 0; i < (w * h / 500).clamp(12, 160); i++) {
          star.color = Colors.white.withValues(
            alpha: 0.25 + r.nextDouble() * 0.6,
          );
          canvas.drawCircle(
            Offset(r.nextDouble() * w, r.nextDouble() * h),
            0.4 + r.nextDouble() * 1.1,
            star,
          );
        }
      case LetterBg.blossom:
        final petal = Paint();
        for (var i = 0; i < (w * h / 900).clamp(6, 70); i++) {
          petal.color = Colors.white.withValues(
            alpha: 0.35 + r.nextDouble() * 0.35,
          );
          canvas.save();
          canvas.translate(r.nextDouble() * w, r.nextDouble() * h);
          canvas.rotate(r.nextDouble() * math.pi);
          canvas.drawOval(
            Rect.fromCenter(center: Offset.zero, width: 7, height: 3.6),
            petal,
          );
          canvas.restore();
        }
      case LetterBg.slate:
        final line = Paint()..color = Colors.white.withValues(alpha: 0.03);
        for (double y = 0; y < h; y += 3) {
          canvas.drawRect(Rect.fromLTWH(0, y, w, 1), line);
        }
    }
  }

  @override
  bool shouldRepaint(_BgPainter old) => old.bg != bg || old.custom != custom;
}

/// A selectable pill: [bg] behind [label] drawn in [font]. Highlighted when [selected].
class StylePill extends StatelessWidget {
  const StylePill({
    super.key,
    required this.label,
    required this.bg,
    required this.selected,
    required this.onTap,
    this.fontFamily,
    this.width = 160,
    this.neutral = false,
    this.custom,
    this.onLongPress,
    this.icon,
  });

  /// Draws an uploaded picture instead of [bg].
  final CustomBg? custom;
  final VoidCallback? onLongPress;

  /// Shown in place of the check mark's slot, before the label (the "+ Upload" pill).
  final IconData? icon;

  final String label;

  /// Fixed so the pills line up in a grid and can be collapsed to one row.
  final double width;
  final LetterBg bg;

  /// Draws the pill on the app's own surface, so only the font is being judged.
  final bool neutral;
  final String? fontFamily;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Container(
          padding: const EdgeInsets.all(2.5),
          decoration: BoxDecoration(
            shape: BoxShape.rectangle,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected ? scheme.primary : Colors.transparent,
              width: 2,
            ),
            boxShadow: selected
                ? Neon.boxGlow(context, scheme.primary, strength: 0.6)
                : null,
          ),
          child: SizedBox(
            width: width,
            child: _surface(
              scheme,
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (selected) ...[
                    Icon(
                      Icons.check,
                      size: 16,
                      color: neutral
                          ? scheme.onSurface
                          : (custom?.ink ?? bg.ink),
                    ),
                    const SizedBox(width: 6),
                  ] else if (icon != null) ...[
                    Icon(icon, size: 16, color: scheme.onSurface),
                    const SizedBox(width: 6),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: fontFamily,
                        fontSize: 16,
                        color: neutral
                            ? scheme.onSurface
                            : (custom?.ink ?? bg.ink),
                        height: 1.2,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _surface(ColorScheme scheme, Widget child) {
    const pad = EdgeInsets.symmetric(horizontal: 14, vertical: 9);
    if (!neutral) {
      return StyledSurface(
        bg: bg,
        custom: custom,
        radius: 999,
        glow: false,
        padding: pad,
        child: child,
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Padding(padding: pad, child: child),
    );
  }
}

/// Draws [bg] onto a canvas without any widget, for the home screen widget's picture.
void paintLetterBg(Canvas canvas, Size size, LetterBg bg, {CustomBg? custom}) =>
    _BgPainter(bg, custom).paint(canvas, size);
