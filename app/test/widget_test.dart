import 'package:flutter_test/flutter_test.dart';
import 'package:verba_amicorum/core/storage.dart';
import 'package:verba_amicorum/core/widget_sync.dart';

void main() {
  test(
    'the widget picture is drawn for a letter, an empty day and a transparent look',
    () async {
      final look = WidgetLook.of(const AppSettings());
      final trans = WidgetLook.of(const AppSettings(widgetTransparent: true));
      for (final (l, m) in [
        (look, 'Hello from a friend'),
        (look, null),
        (trans, 'x' * 150),
      ]) {
        final png = await renderWidgetPng(
          look: l,
          message: m,
          name: 'Ann',
          width: 600,
          height: 300,
          density: 2,
        );
        expect(png.sublist(1, 4), [0x50, 0x4E, 0x47]); // "PNG"
      }
    },
  );

  test('widget settings are saved and restored', () {
    const s = AppSettings(
      widgetSameLook: false,
      widgetTransparent: true,
      widgetTextSize: WidgetTextSize.large,
    );
    final back = AppSettings.fromJson(s.toJson());
    expect(back.widgetSameLook, isFalse);
    expect(back.widgetTransparent, isTrue);
    expect(back.widgetTextSize, WidgetTextSize.large);
    expect(AppSettings.fromJson(null).widgetSameLook, isTrue);
  });

  test('letter pictures are the same size whatever the length', () async {
    final look = WidgetLook.of(const AppSettings());
    final sizes = <String>{};
    for (final m in ['a', 'x' * 150]) {
      final png = await renderWidgetPng(
        look: look,
        message: m,
        name: 'Ann',
        width: 1200,
        height: 800,
        density: 3,
      );
      sizes.add(png.sublist(16, 24).join(','));
    }
    expect(sizes, hasLength(1));
  });
}
