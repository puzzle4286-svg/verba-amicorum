import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbox/core/controller.dart';
import 'package:postbox/core/storage.dart';
import 'package:postbox/main.dart';

import 'support.dart';

Future<void> pumpApp(WidgetTester tester, AppController c) async {
  await tester.runAsync(c.init);
  await tester.pumpWidget(PostboxApp(controller: c));
  await tester.pump();
}

void main() {
  testWidgets('first run shows setup', (tester) async {
    await pumpApp(tester, AppController(MemoryStorage(), httpClient: FakeServer().client));
    expect(find.text('Create my mailbox'), findsOneWidget);
    expect(find.text('Restore from backup key'), findsOneWidget);
    expect(find.text('Invite code'), findsOneWidget);
  });

  // Desktop windows can be short and wide: no overflow at 900 x 408.
  for (final size in [const Size(900, 408), const Size(1280, 800), const Size(420, 800)]) {
    testWidgets('opening a letter, at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final server = FakeServer()..pending = 3;
      final c = AppController(MemoryStorage(StoredData(account: await vectorAccount())), httpClient: server.client);
      await pumpApp(tester, c);

      expect(find.text('3'), findsOneWidget);
      expect(find.text("Open today's letter"), findsOneWidget);

      await tester.tap(find.text("Open today's letter"));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();

      expect(find.text(vector['message'] as String), findsOneWidget);
      expect(find.text('from ${vector['name']}'), findsOneWidget);
      expect(find.text("Open today's letter"), findsNothing);

      await tester.tap(find.text('Letters'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(vector['message'] as String), findsWidgets);

      await tester.tap(find.text('Settings'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.scrollUntilVisible(find.text('Backup key'), 100);
      expect(find.text('Backup key'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Reset mailbox and delete all letters'), 100);
      expect(find.text('Reset mailbox and delete all letters'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
