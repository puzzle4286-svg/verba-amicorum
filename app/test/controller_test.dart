import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:verba_amicorum/core/api.dart';
import 'package:verba_amicorum/core/controller.dart';
import 'package:verba_amicorum/core/crypto.dart';
import 'package:verba_amicorum/core/export.dart';
import 'package:verba_amicorum/core/storage.dart';
import 'package:verba_amicorum/theme/app_theme.dart';
import 'package:verba_amicorum/theme/letter_style.dart';

import 'support.dart';

void main() {
  test(
    'creating a mailbox sends a public key and the invite, and stores the account',
    () async {
      final server = FakeServer();
      final storage = MemoryStorage();
      final c = AppController(storage, httpClient: server.client);
      await c.createMailbox('verba-amicorum.test', inviteCode: ' $goodInvite ');

      expect(c.error, isNull);
      expect(c.account!.link, 'https://verba-amicorum.test/m/abcdefghjkmn');
      expect(c.account!.code, 'ABCD-EFGH-JKMN');
      expect(storage.data.account!.token, 'secret-token');

      final register = server.requests.first;
      expect(
        register.url.toString(),
        'https://verba-amicorum.test/api/mailboxes',
      );
      expect(register.body, contains('"publicKey"'));
      expect(register.body, contains('"inviteCode":"$goodInvite"'));
      expect(
        register.body,
        isNot(contains('privateKey')),
        reason: 'the private key never leaves the device',
      );
    },
  );

  test('a wrong or used invite code does not create a mailbox', () async {
    final server = FakeServer();
    final c = AppController(MemoryStorage(), httpClient: server.client);

    await c.createMailbox(
      'verba-amicorum.test',
      inviteCode: 'WRONG-WRONG-WRONG',
    );
    expect(c.error, ApiException(403, 'bad_invite_code').message);
    expect(c.account, isNull);

    await c.createMailbox('verba-amicorum.test', inviteCode: '  ');
    expect(c.error, contains('invite code'));

    c.clearError();
    await c.createMailbox('verba-amicorum.test', inviteCode: goodInvite);
    expect(c.account, isNotNull);

    // Same code again, on another install: refused.
    final other = AppController(MemoryStorage(), httpClient: server.client);
    await other.createMailbox('verba-amicorum.test', inviteCode: goodInvite);
    expect(other.account, isNull);
  });

  test('rejects an unusable server address', () async {
    final c = AppController(MemoryStorage(), httpClient: FakeServer().client);
    await c.createMailbox('http://evil.example', inviteCode: goodInvite);
    expect(c.error, isNotNull);
    expect(c.account, isNull);
  });

  test(
    'asks the server for letters once a day at most, and not once today is here',
    () async {
      var now = DateTime(2026, 12, 30, 12);
      final server = FakeServer(clock: () => now, letters: 0);
      final storage = MemoryStorage(StoredData(account: await vectorAccount()));
      final c = AppController(
        storage,
        httpClient: server.client,
        clock: () => now,
      );
      int letterCalls() =>
          server.requests.where((r) => r.url.path == '/api/me/letters').length;

      await c.init(); // nothing for today yet: asks
      expect(letterCalls(), 1);
      await c.refresh(
        manual: false,
      ); // same day, still nothing: does not ask again
      await c.refresh(manual: false);
      expect(letterCalls(), 1);
      await c.refresh(); // the button always asks
      expect(letterCalls(), 2);

      now = now.add(const Duration(days: 1)); // a new day: asks once more
      server.addLetters(2);
      await c.refresh(manual: false);
      expect(letterCalls(), 3);
      expect(c.today, isNotNull);
      await c.refresh(manual: false); // today's letter is here: no more asking
      expect(letterCalls(), 3);
    },
  );

  test(
    'downloads every letter the server holds and shows one a day, by itself',
    () async {
      var now = DateTime(2026, 12, 30, 12);
      final server = FakeServer(clock: () => now, letters: 3);
      final storage = MemoryStorage(StoredData(account: await vectorAccount()));
      final c = AppController(
        storage,
        httpClient: server.client,
        clock: () => now,
      );
      await c.init();

      // All three are on this device, and today's is already showing.
      expect(c.letters, hasLength(3));
      expect(storage.data.letters, hasLength(3));
      expect(c.today!.content!.message, vector['message']);
      expect(c.today!.content!.name, vector['name']);
      expect(c.waiting, hasLength(2));
      expect(
        server.letters.where((l) => l['openedAt'] != null),
        hasLength(1),
        reason: 'the server is told',
      );
      expect(
        server.letters,
        hasLength(3),
        reason: 'nothing is deleted on the server',
      );

      // Refreshing the same day never shows a second one.
      await c.refresh();
      expect(c.waiting, hasLength(2));
      expect(c.letters.where((l) => l.opened), hasLength(1));

      // Tomorrow the next one shows, and not the one after.
      now = now.add(const Duration(days: 1));
      await c.refresh();
      expect(c.waiting, hasLength(1));
      expect(c.letters.where((l) => l.opened), hasLength(2));

      // A fresh start shows what was shown without the server.
      final again = AppController(
        storage,
        httpClient: FakeServer(letters: 0).client,
        clock: () => now,
      );
      await again.init();
      expect(again.letters.where((l) => l.opened), hasLength(2));
    },
  );

  test(
    'days the app was closed still show their letters, each under its own day',
    () async {
      var now = DateTime(2026, 12, 30, 12);
      final server = FakeServer(
        clock: () => now,
        letters: 4,
      ); // days 0, 1, 2, 3 from today
      final storage = MemoryStorage(StoredData(account: await vectorAccount()));
      final c = AppController(
        storage,
        httpClient: server.client,
        clock: () => now,
      );
      await c.init();
      expect(c.letters.where((l) => l.opened), hasLength(1));

      // Closed for two days: day 1 and day 2 are due, and day 3 is not.
      now = now.add(const Duration(days: 2));
      await c.refresh();
      final shown = c.letters.where((l) => l.opened).toList()
        ..sort((a, b) => a.openedAt!.compareTo(b.openedAt!));
      expect(shown, hasLength(3));
      expect(
        [for (final l in shown) l.openedAt!.day],
        [30, 31, 1],
        reason: 'each on its own day',
      );
      expect(
        c.today,
        same(shown.last),
        reason: "the letter of today is today's",
      );
      expect(c.waiting, hasLength(1));

      // Another device opened a week later sees the same days, not the day it was opened.
      now = now.add(const Duration(days: 5));
      final two = AppController(
        MemoryStorage(StoredData(account: await vectorAccount())),
        httpClient: server.client,
        clock: () => now,
      );
      await two.init();
      final days = [
        for (final l in two.letters.where((l) => l.opened)) l.openedAt!.day,
      ]..sort();
      expect(days, [
        1,
        2,
        30,
        31,
      ], reason: 'all four, each on the day it was meant for');
    },
  );

  test('a letter for a later day waits for that day', () async {
    var now = DateTime(2026, 12, 30, 12);
    final server = FakeServer(clock: () => now, letters: 0)
      ..addLetters(1, fromDay: 2);
    final c = AppController(
      MemoryStorage(StoredData(account: await vectorAccount())),
      httpClient: server.client,
      clock: () => now,
    );
    await c.init();
    expect(c.letters, hasLength(1), reason: 'downloaded already');
    expect(c.today, isNull);
    now = now.add(const Duration(days: 2));
    await c.refresh();
    expect(c.today, isNotNull);
  });

  test(
    'letters downloaded earlier show up on their day with no connection',
    () async {
      var now = DateTime(2026, 12, 30, 12);
      final server = FakeServer(clock: () => now, letters: 2);
      final storage = MemoryStorage(StoredData(account: await vectorAccount()));
      await (AppController(
        storage,
        httpClient: server.client,
        clock: () => now,
      )).init();

      now = now.add(const Duration(days: 1));
      final offline = AppController(
        storage,
        httpClient: MockClient(
          (_) async => throw const SocketException('offline'),
        ),
        clock: () => now,
      );
      await offline.init();
      expect(offline.today!.openedAt, now);
      expect(offline.letters.where((l) => l.opened), hasLength(2));
    },
  );

  test(
    'a second device gets the letters, and sees the ones the first already showed',
    () async {
      var now = DateTime(2026, 12, 30, 12);
      final server = FakeServer(clock: () => now, letters: 3);
      final one = AppController(
        MemoryStorage(StoredData(account: await vectorAccount())),
        httpClient: server.client,
        clock: () => now,
      );
      await one.init();

      now = now.add(const Duration(days: 1));
      final two = AppController(
        MemoryStorage(StoredData(account: await vectorAccount())),
        httpClient: server.client,
        clock: () => now,
      );
      await two.init();
      expect(two.letters, hasLength(3));
      // Day one's letter was shown on the first device; today's is the second.
      expect(two.letters.where((l) => l.opened), hasLength(2));
      expect(two.waiting, hasLength(1));
    },
  );

  test('letters the server has deleted stay on this device', () async {
    final server = FakeServer(letters: 2);
    final c = AppController(
      MemoryStorage(StoredData(account: await vectorAccount())),
      httpClient: server.client,
    );
    await c.init();
    server.letters.clear(); // the week is over
    await c.refresh();
    expect(c.letters, hasLength(2));
  });

  test('a "shown" the server missed is reported at the next refresh', () async {
    final server = FakeServer()..failOpened = true;
    final c = AppController(
      MemoryStorage(StoredData(account: await vectorAccount())),
      httpClient: server.client,
    );
    await c.init();
    expect(c.today, isNotNull);
    expect(server.letters.single['openedAt'], isNull);

    server.failOpened = false;
    await c.refresh();
    expect(server.letters.single['openedAt'], isNotNull);
  });

  test(
    'custom backgrounds can be added, renamed and deleted; the site never gets them',
    () async {
      final storage = MemoryStorage(StoredData(account: await vectorAccount()));
      final c = AppController(storage, httpClient: FakeServer().client);
      await c.init();
      // A real 1x1 PNG is needed to decode.
      final one = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
      );
      await c.addCustomBg('Beach', one, light: true);
      final id = c.settings.customBgs.single.id;
      expect(c.settings.letterCustom, id);
      expect(c.settings.inkColor, c.settings.customBgs.single.ink);
      expect(
        c.settings.siteBg,
        'oldPaper',
        reason: 'the website shows the default paper',
      );
      expect(await storage.loadBgImage(id), isNotNull);
      await c.renameCustomBg(id, 'Sea');
      expect(c.settings.customBgs.single.name, 'Sea');
      await c.deleteCustomBg(id);
      expect(c.settings.customBgs, isEmpty);
      expect(c.settings.letterCustom, isNull);
      expect(await storage.loadBgImage(id), isNull);
      // Survives a save and load.
      await c.addCustomBg('Again', one, light: false, forWidget: true);
      final back = AppSettings.fromJson(c.settings.toJson());
      expect(back.customBgs.single.name, 'Again');
      expect(back.widgetCustom, back.customBgs.single.id);
    },
  );

  test(
    'deleting letters on the device keeps the mailbox and does not bring them back',
    () async {
      final server = FakeServer(letters: 2);
      final storage = MemoryStorage(StoredData(account: await vectorAccount()));
      final c = AppController(storage, httpClient: server.client);
      await c.init();
      expect(c.letters, hasLength(2));
      await c.clearLettersOnDevice();
      expect(c.letters, isEmpty);
      expect(storage.data.letters, isEmpty);
      expect(c.account, isNotNull);
      await c.refresh(); // the server still holds them
      expect(c.letters, isEmpty);
    },
  );

  test('forgetting the device clears the account and its letters', () async {
    final storage = MemoryStorage(StoredData(account: await vectorAccount()));
    final c = AppController(storage, httpClient: FakeServer().client);
    await c.init();
    expect(storage.data.letters, isNotEmpty);
    await c.forgetDevice();
    expect(storage.data.account, isNull);
    expect(storage.data.letters, isEmpty);
  });

  test(
    'a mailbox the server no longer has is reported, and starting over keeps the shown letters',
    () async {
      final server = FakeServer(letters: 2);
      final storage = MemoryStorage(StoredData(account: await vectorAccount()));
      final c = AppController(storage, httpClient: server.client);
      await c.init();
      expect(c.letters.where((l) => l.opened), hasLength(1));
      expect(c.mailboxRemoved, isFalse);

      server.removed =
          true; // deleted by the server owner, or unused for 6 months
      await c.refresh();
      expect(c.mailboxRemoved, isTrue);
      expect(c.error, isNull, reason: 'a clear notice, not an error line');
      expect(c.account, isNotNull);

      await c.startOver();
      expect(c.account, isNull);
      expect(c.mailboxRemoved, isFalse);
      expect(
        c.letters,
        hasLength(1),
        reason: 'the one that was shown is kept; the waiting one is not',
      );
      expect(c.letters.single.id, lessThan(0));
      expect(storage.data.account, isNull);
      expect(storage.data.letters, hasLength(1));
    },
  );

  test('pausing the mailbox is sent to the server', () async {
    final server = FakeServer();
    final c = AppController(
      MemoryStorage(StoredData(account: await vectorAccount())),
      httpClient: server.client,
    );
    await c.init();
    expect(c.status!.paused, isFalse);
    await c.setPaused(true);
    expect(server.paused, isTrue);
    expect(c.status!.paused, isTrue);
    await c.setPaused(false);
    expect(c.status!.paused, isFalse);
  });

  test(
    'a new code replaces the old one and is stored; letters are kept',
    () async {
      final server = FakeServer();
      final storage = MemoryStorage(StoredData(account: await vectorAccount()));
      final c = AppController(storage, httpClient: server.client);
      await c.init();
      await c.rotateLink();
      expect(c.account!.link, 'https://verba-amicorum.test/m/newlinkid123');
      expect(storage.data.account!.id, 'newlinkid123');
      expect(c.letters, hasLength(1));
    },
  );

  test(
    'resetting deletes every letter here and on the server, and changes the code',
    () async {
      final server = FakeServer(letters: 3);
      final storage = MemoryStorage(StoredData(account: await vectorAccount()));
      final c = AppController(storage, httpClient: server.client);
      await c.init();
      expect(c.letters, hasLength(3));

      await c.resetMailbox();
      expect(c.letters, isEmpty);
      expect(storage.data.letters, isEmpty);
      expect(c.account!.id, 'resetlinkid1');
      expect(c.status!.weekCount, 0);
    },
  );

  test('picks up a code changed on another device', () async {
    final server = FakeServer()..linkId = 'changedelsewhere';
    final storage = MemoryStorage(StoredData(account: await vectorAccount()));
    final c = AppController(storage, httpClient: server.client);
    await c.init();
    expect(c.account!.id, 'changedelsewhere');
    expect(storage.data.account!.id, 'changedelsewhere');
  });

  test(
    'a changed look is sent to the server once, and again only after another change',
    () async {
      final server = FakeServer();
      final c = AppController(MemoryStorage(), httpClient: server.client);
      await c.createMailbox('verba-amicorum.test', inviteCode: goodInvite);
      int styleCalls() =>
          server.requests.where((r) => r.url.path == '/api/me/style').length;

      await c.syncLook(); // first time: the server has never been told
      expect(styleCalls(), 1);
      expect(server.style, {
        'appearance': 'dark',
        'accent': 'teal',
        'font': 'gentium',
        'bg': 'oldPaper',
        'ink': 'auto',
      });

      await c.syncLook(); // nothing changed
      expect(styleCalls(), 1);

      await c.updateSettings(
        c.settings.copyWith(
          appearance: AppearanceMode.light,
          accent: AccentPalette.rose,
          letterFont: LetterFont.typewriter,
          letterBg: LetterBg.ocean,
        ),
      );
      expect(
        styleCalls(),
        1,
        reason: 'sent when the app closes, not on every click',
      );
      await c.syncLook();
      expect(styleCalls(), 2);
      expect(server.style, {
        'appearance': 'light',
        'accent': 'rose',
        'font': 'typewriter',
        'bg': 'ocean',
        'ink': 'auto',
      });
    },
  );

  test(
    'a look that could not be sent is tried again at the next start',
    () async {
      final server = FakeServer();
      final storage = MemoryStorage();
      final c = AppController(storage, httpClient: server.client);
      await c.createMailbox('verba-amicorum.test', inviteCode: goodInvite);
      await c.updateSettings(c.settings.copyWith(letterBg: LetterBg.slate));
      expect(storage.data.sentLook, isNull);

      final later = AppController(storage, httpClient: server.client);
      await later.init();
      await Future<void>.delayed(Duration.zero);
      expect(server.style?['bg'], 'slate');
      expect(storage.data.sentLook, contains('slate'));
    },
  );

  test(
    'importing an export adds the letters and settings, and never twice',
    () async {
      final received = DateTime.utc(2026, 12, 20, 9);
      final csv = buildExportCsv(
        letters: [
          Letter(
            id: 7,
            receivedAt: received,
            openedAt: DateTime.utc(2026, 12, 21, 9),
            content: const LetterContent(
              message: 'From the other device',
              name: 'Jo',
            ),
          ),
          Letter(
            id: 8,
            receivedAt: received.add(const Duration(days: 1)),
            openedAt: DateTime.utc(2026, 12, 22, 9),
            content: const LetterContent(message: '=1+1', name: ''),
          ),
        ],
        settings: const AppSettings(
          appearance: AppearanceMode.light,
          letterBg: LetterBg.slate,
        ),
        now: DateTime.utc(2026, 12, 29),
      );
      final storage = MemoryStorage(StoredData(account: await vectorAccount()));
      final c = AppController(
        storage,
        httpClient: FakeServer(letters: 0).client,
      );
      await c.init();

      final first = await c.importCsv(csv);
      expect(first, 'Imported: 2 letters added, settings restored.');
      expect(
        c.letters.map((l) => l.content!.message),
        containsAll(['From the other device', '=1+1']),
      );
      expect(c.letters.every((l) => l.opened), isTrue);
      expect(
        c.letters.map((l) => l.id).toSet(),
        hasLength(2),
        reason: 'each gets an id of its own',
      );
      expect(c.settings.appearance, AppearanceMode.light);
      expect(c.settings.letterBg, LetterBg.slate);
      expect(storage.data.letters, hasLength(2));

      expect(
        await c.importCsv(csv),
        'Imported: 0 letters added, 2 already here.',
      );
      expect(c.letters, hasLength(2));
      expect(
        await c.importCsv('not,a,real,export\n1,2,3,4'),
        'This is not a Verba Amicorum export.',
      );
    },
  );

  test(
    'importing marks a letter opened that this device only has unopened',
    () async {
      final server = FakeServer(letters: 0)
        ..addLetters(1, fromDay: 3); // not due yet, so still unopened
      final c = AppController(
        MemoryStorage(StoredData(account: await vectorAccount())),
        httpClient: server.client,
      );
      await c.init();
      final mine = c.letters.single;
      expect(mine.opened, isFalse);

      final csv = buildExportCsv(
        letters: [
          Letter(
            id: 1,
            receivedAt: mine.receivedAt,
            openedAt: DateTime.utc(2026, 12, 29, 9),
            content: mine.content,
          ),
        ],
        settings: const AppSettings(),
        now: DateTime.utc(2026, 12, 29),
      );
      expect(
        await c.importCsv(csv),
        'Imported: 0 letters added, 1 marked as opened.',
      );
      expect(c.letters.single.opened, isTrue);
      expect(
        c.letters.single.id,
        mine.id,
        reason: 'still the server\'s letter',
      );
    },
  );

  test('formatCode groups a code for reading', () {
    expect(formatCode('abcdefghjkmn'), 'ABCD-EFGH-JKMN');
  });

  test('normalizeServerUrl', () {
    expect(
      normalizeServerUrl('verba-amicorum.example.workers.dev/'),
      'https://verba-amicorum.example.workers.dev',
    );
    expect(
      normalizeServerUrl('http://localhost:8787'),
      'http://localhost:8787',
    );
    expect(normalizeServerUrl('http://example.com'), isNull);
    expect(normalizeServerUrl('  '), isNull);
  });
}
