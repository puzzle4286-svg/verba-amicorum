// The Android home screen widget: shows today's letter on the same paper as the app.
//
// The picture is drawn here (the widget cannot use the app's fonts or paper itself) and handed to
// the native widget, which only has to show it. It works without the app being open: a background
// job (see [widgetBackgroundTask]) fetches new letters, opens today's, and redraws the widget.
// At midnight the native side swaps to the "No letter yet" picture until that job has run.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:home_widget/home_widget.dart';
import 'package:path_provider/path_provider.dart';
import 'package:workmanager/workmanager.dart';

import '../theme/app_theme.dart';
import '../theme/letter_style.dart';
import 'controller.dart';
import 'storage.dart';

const _provider = 'dev.verba.amicorum.LetterWidgetProvider';
const _taskName = 'verba-widget-refresh';

/// What the widget shows, drawn by [renderWidgetPng].
class WidgetLook {
  const WidgetLook({
    required this.font,
    required this.bg,
    required this.custom,
    required this.transparent,
    required this.lightText,
    required this.textScale,
    required this.showName,
    required this.ink,
    required this.grayscale,
  });

  factory WidgetLook.of(AppSettings s) => WidgetLook(
    font: s.effectiveWidgetFont,
    bg: s.effectiveWidgetBg,
    custom: s.effectiveWidgetCustom,
    transparent: s.widgetTransparent,
    lightText: s.widgetLightText,
    textScale: s.widgetTextSize.scale,
    showName: s.widgetShowName,
    ink: s.effectiveWidgetInk,
    grayscale: s.style.colourless,
  );

  final LetterFont font;
  final LetterBg bg;
  final CustomBg? custom;
  final bool transparent;
  final bool lightText;
  final double textScale;
  final bool showName;

  /// Text colour on the paper (see [AppSettings.inkColor]).
  final Color ink;

  /// The app's Grayscale style turns everything grey, so the widget does too.
  final bool grayscale;
}

/// Draws the widget: the letter (or [message] null for "No letter yet") on its paper, [width] x
/// [height] pixels. [density] is pixels per dp, so sizes match what the app looks like.
Future<List<int>> renderWidgetPng({
  required WidgetLook look,
  required String? message,
  required String name,
  required int width,
  required int height,
  required double density,
  bool paperOnly = false,
  String? footer,
  bool watermark = false,
}) async {
  final size = Size(width.toDouble(), height.toDouble());
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final radius = 22 * density;
  canvas.clipRRect(
    RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)),
  );
  if (look.grayscale) {
    canvas.saveLayer(
      Offset.zero & size,
      Paint()..colorFilter = const ColorFilter.matrix(grayscaleMatrix),
    );
  }
  // The paper is drawn in dp, exactly as in the app, then scaled up to pixels.
  if (!look.transparent) {
    canvas.save();
    canvas.scale(density);
    paintLetterBg(
      canvas,
      Size(size.width / density, size.height / density),
      look.bg,
      custom: look.custom,
    );
    canvas.restore();
  }

  final ink = look.transparent
      ? (look.lightText ? Colors.white : const Color(0xFF1B1B1B))
      : look.ink;
  final soft = softInk(ink);
  final pad = math.min(16 * density, size.height * 0.12);
  // Room for the small "made by" line along the bottom.
  final markH = watermark ? 18 * density : 0.0;
  final inner = Size(size.width - 2 * pad, size.height - 2 * pad - markH);
  final family = look.font.family;

  TextPainter text(String s, double sp, Color c, {double h = 1.25}) =>
      TextPainter(
        text: TextSpan(
          text: s,
          style: TextStyle(
            fontFamily: family,
            fontSize: sp * density,
            height: h,
            color: c,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: inner.width);

  if (paperOnly) {
    // Only the paper: the home screen draws the text itself, at the widget's exact size.
  } else if (message == null) {
    final p = text(
      'No letter yet',
      math.min(20 * look.textScale, inner.height / density / 1.4),
      soft,
    );
    p.paint(
      canvas,
      Offset((size.width - p.width) / 2, (size.height - p.height) / 2),
    );
  } else {
    // The largest text that fits, never bigger than the app's own 28. A thin widget gets smaller
    // text, and drops the sender if the letter would not fit otherwise.
    final gap = 6 * density;
    TextPainter? body, label;
    for (final withLabel in look.showName ? [true, false] : [false]) {
      for (var sp = 28 * look.textScale; sp >= (withLabel ? 10 : 7); sp -= 1) {
        final b = text(message, sp, ink);
        final l = withLabel
            ? text(
                footer ?? 'from $name',
                math.min(15 * look.textScale, sp * 0.62),
                soft,
                h: 1.2,
              )
            : null;
        body = b;
        label = l;
        if (b.height + (l == null ? 0 : l.height + gap) <= inner.height) break;
      }
      final fits =
          body!.height + (label == null ? 0 : label.height + gap) <=
          inner.height;
      if (fits) break;
    }
    final used = body!.height + (label == null ? 0 : label.height + gap);
    final top = pad + ((inner.height - used) / 2).clamp(0, double.infinity);
    body.paint(canvas, Offset(pad, top));
    label?.paint(canvas, Offset(pad, top + body.height + gap));
  }

  if (watermark && !paperOnly) {
    final mark = TextPainter(
      text: TextSpan(
        text: 'Made with Verba Amicorum',
        style: TextStyle(
          fontFamily: family,
          fontSize: 11 * density,
          color: softInk(ink).withValues(alpha: 0.7),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: inner.width);
    mark.paint(
      canvas,
      Offset(
        size.width - pad - mark.width,
        size.height - pad * 0.7 - mark.height,
      ),
    );
  }

  if (look.grayscale) canvas.restore();
  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

/// Pushes the current look and today's letter to the home screen widgets. Android only. Every
/// widget on the home screen has its own size, so each gets a picture drawn for it.
Future<void> pushWidget(AppController c) async {
  if (!Platform.isAndroid || c.account == null) return;
  try {
    final dir = await getApplicationSupportDirectory();
    final look = WidgetLook.of(c.settings);
    final letter = c.today;
    final today = letter == null
        ? null
        : (letter.content?.message ?? "This letter couldn't be decrypted.");
    final name = letter == null ? '' : _author(letter);
    final day = dayIndexOf(DateTime.now());

    // The paper only; the native widget draws the text itself at the widget's exact size, so
    // it can never be stretched.
    Future<void> draw(String suffix, int w, int h, [String? size]) async {
      var density = 2.0;
      while (w * density * h * density > 1100000) {
        density -= 0.2;
      }
      final png = await renderWidgetPng(
        look: look,
        message: null,
        name: '',
        width: (w * density).round(),
        height: (h * density).round(),
        density: density,
        paperOnly: true,
      );
      final f = File('${dir.path}/widget-paper$suffix.png');
      await f.writeAsBytes(png, flush: true);
      // Resized again while drawing: a newer redraw is on its way, and this one is stale.
      if (size != null &&
          await HomeWidget.getWidgetData<String>('size$suffix') != size) {
        return;
      }
      await HomeWidget.saveWidgetData<String>('paper$suffix', f.path);
    }

    final ids = ((await HomeWidget.getWidgetData<String>('widgetIds')) ?? '')
        .split(',')
        .where((e) => e.isNotEmpty);
    for (final id in ids) {
      final size = await HomeWidget.getWidgetData<String>('size_$id');
      final wh = size?.split(',').map(int.tryParse).toList();
      if (wh == null || wh.length != 2 || wh[0] == null || wh[1] == null) {
        continue;
      }
      await draw('_$id', wh[0]!.clamp(40, 800), wh[1]!.clamp(40, 800), size);
    }
    // For a widget the native side has not told us about yet.
    await draw('', 250, 150);

    final ink = look.transparent
        ? (look.lightText ? Colors.white : const Color(0xFF1B1B1B))
        : look.ink;
    int argb(Color c) {
      var k = c;
      if (look.grayscale) {
        final g = (0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b).clamp(0.0, 1.0);
        k = Color.from(alpha: c.a, red: g, green: g, blue: g);
      }
      return k.toARGB32();
    }

    await HomeWidget.saveWidgetData<String>('message', today ?? '');
    await HomeWidget.saveWidgetData<String>('author', name);
    await HomeWidget.saveWidgetData<String>(
      'fontFile',
      'flutter_assets/assets/fonts/${_fontFiles[look.font.family] ?? 'Gentium.ttf'}',
    );
    await HomeWidget.saveWidgetData<int>('ink', argb(ink));
    await HomeWidget.saveWidgetData<int>('softInk', argb(softInk(ink)));
    await HomeWidget.saveWidgetData<String>('textScale', '${look.textScale}');
    await HomeWidget.saveWidgetData<bool>('showName', look.showName);
    await HomeWidget.saveWidgetData<int>('letterDay', today == null ? -1 : day);
    await HomeWidget.updateWidget(qualifiedAndroidName: _provider);
  } on Object {
    // The widget is a nicety; never let it break the app.
  }
}

const _fontFiles = {
  'Gentium': 'Gentium.ttf',
  'Libertine': 'Libertine.otf',
  'LibertineItalic': 'LibertineItalic.otf',
  'LibertineDisplay': 'LibertineDisplay.otf',
  'Biolinum': 'Biolinum.otf',
  'Lato': 'Lato.ttf',
  'Typewriter': 'Typewriter.ttf',
};

String _author(Letter l) {
  final n = (l.content?.name ?? '').trim();
  return n.isEmpty ? 'Anonymous' : n;
}

/// Starts the background refreshes: every few hours, and once shortly after the next midnight.
Future<void> scheduleWidgetRefresh() async {
  if (!Platform.isAndroid) return;
  try {
    await HomeWidget.registerInteractivityCallback(widgetRedraw);
    final wm = Workmanager();
    await wm.initialize(widgetBackgroundTask);
    await wm.registerPeriodicTask(
      'verba-widget-periodic',
      _taskName,
      frequency: const Duration(hours: 3),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
      constraints: Constraints(networkType: NetworkType.connected),
    );
    await _scheduleMidnight(wm);
  } on Object {
    // No background refresh: the widget still updates when the app is opened.
  }
}

Future<void> _scheduleMidnight(Workmanager wm) async {
  final now = DateTime.now();
  final next = DateTime(now.year, now.month, now.day + 1, 0, 5);
  await wm.registerOneOffTask(
    'verba-widget-midnight',
    _taskName,
    initialDelay: next.difference(now),
    existingWorkPolicy: ExistingWorkPolicy.replace,
    constraints: Constraints(networkType: NetworkType.connected),
  );
}

/// Runs in the background: looks for today's letter (asking the server if it is not here yet) and
/// redraws the widget. [AppController.init] already refreshes when there is a mailbox.
@pragma('vm:entry-point')
void widgetRedraw(Uri? _) async {
  // The widget was resized: draw it again at its new size, from what is already on this device.
  WidgetsFlutterBinding.ensureInitialized();
  final controller = AppController(FileStorage());
  try {
    await controller.init(fetch: false);
    await pushWidget(controller);
  } finally {
    controller.dispose();
  }
}

@pragma('vm:entry-point')
void widgetBackgroundTask() {
  Workmanager().executeTask((task, input) async {
    WidgetsFlutterBinding.ensureInitialized();
    final controller = AppController(FileStorage());
    try {
      await controller.init();
      await pushWidget(controller);
      await _scheduleMidnight(Workmanager());
    } finally {
      controller.dispose();
    }
    return true;
  });
}

/// Redraws the widget whenever what it shows changes in the running app.
class WidgetPusher {
  WidgetPusher(this._c) {
    _c.addListener(_changed);
    _changed();
  }

  final AppController _c;
  String? _last;
  Timer? _timer;

  void _changed() {
    final l = _c.today;
    final s = _c.settings;
    final sig =
        '${_c.account?.id}|${l?.id}|${l?.content?.message}|${l?.content?.name}|'
        '${s.letterInk.name}|${s.widgetInk.name}|${s.widgetSameLook}|${s.style.name}|${WidgetLook.of(s).font.name}|${WidgetLook.of(s).bg.name}|${WidgetLook.of(s).custom?.id}|${s.widgetTransparent}|'
        '${s.widgetLightText}|${s.widgetTextSize.name}|${s.widgetShowName}|${dayIndexOf(DateTime.now())}';
    if (sig == _last) return;
    _last = sig;
    _timer?.cancel();
    _timer = Timer(
      const Duration(milliseconds: 600),
      () => unawaited(pushWidget(_c)),
    );
  }
}
