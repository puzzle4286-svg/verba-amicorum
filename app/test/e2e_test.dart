// End-to-end against a real (local) Worker:
//   cd server && npm run dev            # in one terminal
//   cd app && POSTBOX_E2E_SERVER=http://localhost:8787 flutter test test/e2e_test.dart
// A letter is sent by the website's own crypto code (via Node), then opened here.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:postbox/core/controller.dart';
import 'package:postbox/core/storage.dart';

void main() {
  final server = Platform.environment['POSTBOX_E2E_SERVER'];

  test('register -> receive from the website -> open -> decrypt', () async {
    final c = AppController(MemoryStorage());
    await c.createMailbox(server!);
    expect(c.error, isNull);
    final id = c.account!.id;

    // Each sender gets their own (fake, local-only) address so the per-client limit doesn't interfere.
    var n = 0;
    Future<int> send(String text, String name, [String? ip]) async {
      final r = await Process.run('node', [
        '../tools/send-letter.mjs', server, id, text, name, ip ?? '203.0.113.${++n}',
      ]);
      return r.exitCode;
    }

    expect(await send('First letter ✉️', 'Ann', '192.0.2.1'), 0);
    expect(await send('Second letter', '', '192.0.2.1'), 0);
    // The same client may not keep going: two a day per mailbox.
    expect(await send('Third from same client', '', '192.0.2.1'), isNot(0));
    await c.refresh();
    expect(c.status!.pending, 2);
    expect(c.status!.weekCount, 2);
    expect(c.today, isNull);

    await c.openToday();
    expect(c.error, isNull);
    expect(c.today!.content!.message, 'First letter ✉️');
    expect(c.today!.content!.name, 'Ann');
    expect(c.status!.pending, 1);

    await c.openToday(); // second one the same day is refused
    expect(c.error, isNotNull);
    expect(c.letters, hasLength(1));

    // Fill the week: 7 total, the 8th is refused.
    for (var i = 0; i < 5; i++) {
      expect(await send('filler $i', ''), 0);
    }
    expect(await send('one too many', ''), isNot(0));
  }, skip: server == null ? 'set POSTBOX_E2E_SERVER to run' : false);
}
