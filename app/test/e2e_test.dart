// End-to-end against a real (local) Worker:
//   cd server && cp .dev.vars.example .dev.vars && npm run dev     # in one terminal
//   cd app && VERBA_E2E_SERVER=http://localhost:8787 flutter test test/e2e_test.dart
// An invite is made with the admin script, a letter is sent by the website's own crypto code
// (via Node), then opened and saved here.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verba_amicorum/core/controller.dart';
import 'package:verba_amicorum/core/storage.dart';

void main() {
  final server = Platform.environment['VERBA_E2E_SERVER'];

  Future<String> newInvite() async {
    final r = await Process.run('node', [
      'scripts/invite.mjs',
      '1',
      '--local',
    ], workingDirectory: '../server');
    expect(r.exitCode, 0, reason: '${r.stderr}');
    return RegExp(
      r'[A-Z2-9]{4}-[A-Z2-9]{4}-[A-Z2-9]{4}',
    ).firstMatch('${r.stdout}')!.group(0)!;
  }

  test(
    'invite -> register -> receive from the website -> open -> save -> reset',
    () async {
      final storage = MemoryStorage();
      final c = AppController(storage);
      final invite = await newInvite();

      await c.createMailbox(server!, inviteCode: invite);
      expect(c.error, isNull);
      final id = c.account!.id;

      // The invite works once.
      final second = AppController(MemoryStorage());
      await second.createMailbox(server, inviteCode: invite);
      expect(second.account, isNull);

      var n = 0;
      Future<int> send(String text, String name) async {
        final r = await Process.run('node', [
          '../tools/send-letter.mjs',
          server,
          id,
          text,
          name,
          '203.0.113.${++n}',
        ]);
        return r.exitCode;
      }

      expect(await send('First letter ✉️', 'Ann'), 0);
      expect(await send('Second letter', ''), 0);
      await c.refresh();
      expect(
        c.waiting,
        hasLength(1),
        reason: "one is showing, one waits for tomorrow",
      );
      expect(c.status!.weekCount, 2);

      expect(c.today!.content!.message, 'First letter ✉️');
      expect(c.today!.content!.name, 'Ann');
      expect(
        storage.data.letters,
        hasLength(2),
        reason: 'both letters were downloaded',
      );

      await c.refresh(); // a second one the same day never shows
      expect(c.letters.where((l) => l.opened), hasLength(1));

      // Fill the week (7 at most, and no more than the days left), from one guest address; then it is full.
      var sent = 2;
      while ((await Process.run('node', [
            '../tools/send-letter.mjs',
            server,
            id,
            'filler $sent',
            '',
            '198.51.100.9',
          ])).exitCode ==
          0) {
        sent++;
      }
      expect(sent, lessThanOrEqualTo(7));
      await c.refresh();
      expect(c.status!.full, isTrue);

      // Reset: everything is gone and the old code stops working.
      await c.resetMailbox();
      expect(c.letters, isEmpty);
      expect(c.account!.id, isNot(id));
      expect(await send('to the old code', ''), isNot(0));
    },
    skip: server == null ? 'set VERBA_E2E_SERVER to run' : false,
  );
}
