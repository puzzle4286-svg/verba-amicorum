import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verba_amicorum/core/controller.dart';
import 'package:verba_amicorum/core/crypto.dart';
import 'package:verba_amicorum/core/storage.dart';
import 'package:verba_amicorum/core/updater.dart';
import 'package:verba_amicorum/main.dart';

import 'support.dart';

Future<void> pumpApp(WidgetTester tester, AppController c) async {
  await tester.runAsync(c.init);
  await tester.pumpWidget(VerbaApp(controller: c));
  await tester.pump();
}

void main() {
  testWidgets('first run shows setup', (tester) async {
    await pumpApp(
      tester,
      AppController(MemoryStorage(), httpClient: FakeServer().client),
    );
    expect(find.text('Create my mailbox'), findsOneWidget);
    expect(find.text('Restore from backup key'), findsOneWidget);
    expect(find.text('Invite code'), findsOneWidget);
  });

  testWidgets(
    'a new version is offered in a banner along the bottom when the app opens',
    (tester) async {
      final c = AppController(
        MemoryStorage(StoredData(account: await vectorAccount())),
        httpClient: FakeServer().client,
      );
      await pumpApp(tester, c);
      expect(find.textContaining('is available'), findsNothing);

      c.update = UpdateInfo(
        version: '9.9.9',
        tarUrl: Uri.parse('https://github.com/a'),
        sumUrl: Uri.parse('https://github.com/b'),
      );
      c.notifyListeners();
      await tester.pump();

      expect(find.textContaining('Version 9.9.9 is available'), findsOneWidget);
      expect(find.text('Update now'), findsOneWidget);
      final bottom = tester.getBottomLeft(find.text('Update now')).dy;
      expect(
        bottom,
        greaterThan(
          tester.view.physicalSize.height / tester.view.devicePixelRatio * 0.8,
        ),
        reason: 'along the bottom of the window',
      );
    },
  );

  // Desktop windows can be short and wide: no overflow at 900 x 408.
  for (final size in [
    const Size(900, 408),
    const Size(1280, 800),
    const Size(420, 800),
  ]) {
    testWidgets('opening a letter, at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final server = FakeServer(letters: 3);
      final c = AppController(
        MemoryStorage(StoredData(account: await vectorAccount())),
        httpClient: server.client,
      );
      await pumpApp(tester, c);

      // Today's letter shows by itself; there is nothing to press.
      expect(find.text("Open today's letter"), findsNothing);
      expect(find.textContaining('more on the way'), findsNothing);
      expect(find.text(vector['message'] as String), findsOneWidget);
      expect(find.text('from ${vector['name']}'), findsOneWidget);

      expect(find.byType(NavigationBar), findsNothing);
      expect(
        find.text('Your code'),
        findsNothing,
        reason: 'the code lives in Settings',
      );
      await tester.scrollUntilVisible(
        find.text('Past letters'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Past letters'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.byTooltip('Settings'),
        -100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      final settingsList = find
          .descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('Background'),
        100,
        scrollable: settingsList,
      );
      expect(find.text('Letters'), findsOneWidget, reason: 'its own section');
      expect(
        find.text('Typewriter'),
        findsNothing,
        reason: 'font starts collapsed to one row',
      );
      await tester.ensureVisible(find.text('Background'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Background'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Ocean'));
      await tester.tap(find.text('Ocean'));
      await tester.pumpAndSettle();
      expect(c.settings.letterBg.label, 'Ocean');
      await tester.scrollUntilVisible(
        find.text('Your code'),
        100,
        scrollable: settingsList,
      );
      expect(find.text('Your code'), findsOneWidget);
      expect(find.text('ABCD-EFGH-JKMN'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Backup key'),
        100,
        scrollable: settingsList,
      );
      expect(find.text('Backup key'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Reset mailbox'),
        100,
        scrollable: settingsList,
      );
      expect(find.text('Reset mailbox'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'past letters are listed newest first under today, in one style',
    (tester) async {
      tester.view.physicalSize = const Size(900, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final now = DateTime.now();
      Letter l(int id, int daysAgo, String m) => Letter(
        id: id,
        openedAt: DateTime(
          now.year,
          now.month,
          now.day,
          9,
        ).subtract(Duration(days: daysAgo)),
        receivedAt: now,
        content: LetterContent(message: m, name: ''),
      );
      // Stored out of order on purpose.
      final storage = MemoryStorage(
        StoredData(
          account: await vectorAccount(),
          letters: [
            l(1, 9, 'oldest'),
            l(3, 2, 'newer'),
            l(2, 5, 'middle'),
            l(4, 0, 'today one'),
          ],
        ),
      );
      final c = AppController(storage, httpClient: FakeServer().client);
      await pumpApp(tester, c);

      expect(find.text("Today's letter"), findsOneWidget);
      expect(find.text('today one'), findsOneWidget);
      final y = [
        for (final t in ['newer', 'middle', 'oldest'])
          tester.getTopLeft(find.text(t)).dy,
      ];
      expect(y[0] < y[1] && y[1] < y[2], isTrue, reason: 'newest first');
      expect(tester.getTopLeft(find.byType(Divider).first).dy < y[0], isTrue);
      // Uniform: same height, and "Anonymous" when there is no name.
      expect(find.textContaining('Anonymous · '), findsNWidgets(3));
      final h = [
        for (final t in ['newer', 'middle', 'oldest'])
          tester
              .getSize(
                find
                    .ancestor(of: find.text(t), matching: find.byType(SizedBox))
                    .first,
              )
              .height,
      ];
      expect(h.toSet(), {74.0});
    },
  );
}
