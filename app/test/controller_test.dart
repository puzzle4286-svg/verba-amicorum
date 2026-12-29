import 'package:flutter_test/flutter_test.dart';
import 'package:verba_amicorum/core/api.dart';
import 'package:verba_amicorum/core/controller.dart';
import 'package:verba_amicorum/core/storage.dart';

import 'support.dart';

void main() {
  test('creating a mailbox sends a public key and the invite, and stores the account', () async {
    final server = FakeServer();
    final storage = MemoryStorage();
    final c = AppController(storage, httpClient: server.client);
    await c.createMailbox('verba-amicorum.test', inviteCode: ' $goodInvite ');

    expect(c.error, isNull);
    expect(c.account!.link, 'https://verba-amicorum.test/m/abcdefghjkmn');
    expect(c.account!.code, 'ABCD-EFGH-JKMN');
    expect(storage.data.account!.token, 'secret-token');

    final register = server.requests.first;
    expect(register.url.toString(), 'https://verba-amicorum.test/api/mailboxes');
    expect(register.body, contains('"publicKey"'));
    expect(register.body, contains('"inviteCode":"$goodInvite"'));
    expect(register.body, isNot(contains('privateKey')), reason: 'the private key never leaves the device');
  });

  test('a wrong or used invite code does not create a mailbox', () async {
    final server = FakeServer();
    final c = AppController(MemoryStorage(), httpClient: server.client);

    await c.createMailbox('verba-amicorum.test', inviteCode: 'WRONG-WRONG-WRONG');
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

  test('opens one letter, saves it on this device, and the server deletes its copy', () async {
    final server = FakeServer();
    final storage = MemoryStorage(StoredData(account: await vectorAccount()));
    final c = AppController(storage, httpClient: server.client);
    await c.init();
    expect(c.status!.pending, 1);
    expect(c.today, isNull);

    await c.openToday();
    expect(c.today!.content!.message, vector['message']);
    expect(c.today!.content!.name, vector['name']);
    expect(c.status!.openedToday, isTrue);

    // Saved locally, confirmed to the server, which no longer holds it.
    expect(storage.data.letters, hasLength(1));
    expect(server.opened, isEmpty);

    // A fresh start shows the letter without needing the server to have it.
    final again = AppController(storage, httpClient: FakeServer().client);
    await again.init();
    expect(again.letters.single.content!.message, vector['message']);

    await c.openToday();
    expect(c.error, ApiException(429, 'already_opened_today').message);
  });

  test('if confirming fails, the letter is kept and not duplicated on the next refresh', () async {
    final server = FakeServer()..failAck = true;
    final storage = MemoryStorage(StoredData(account: await vectorAccount()));
    final c = AppController(storage, httpClient: server.client);
    await c.init();
    await c.openToday();
    expect(c.letters, hasLength(1));
    expect(server.opened, hasLength(1)); // still on the server: not lost

    server.failAck = false;
    await c.refresh();
    expect(c.letters, hasLength(1));
    expect(server.opened, isEmpty);
  });

  test('restores from a backup code', () async {
    final server = FakeServer()..openedToday = true;
    final original = await vectorAccount();
    final c = AppController(MemoryStorage(), httpClient: server.client);

    await c.restore('nonsense');
    expect(c.error, isNotNull);
    c.clearError();

    await c.restore(original.backupCode());
    expect(c.account!.id, original.id);
    expect(c.account!.keys.publicKey, original.keys.publicKey);
  });

  test('forgetting the device clears the account and its letters', () async {
    final storage = MemoryStorage(StoredData(account: await vectorAccount()));
    final c = AppController(storage, httpClient: FakeServer().client);
    await c.init();
    await c.openToday();
    expect(storage.data.letters, isNotEmpty);
    await c.forgetDevice();
    expect(storage.data.account, isNull);
    expect(storage.data.letters, isEmpty);
  });

  test('pausing the mailbox is sent to the server', () async {
    final server = FakeServer();
    final c = AppController(MemoryStorage(StoredData(account: await vectorAccount())), httpClient: server.client);
    await c.init();
    expect(c.status!.paused, isFalse);
    await c.setPaused(true);
    expect(server.paused, isTrue);
    expect(c.status!.paused, isTrue);
    await c.setPaused(false);
    expect(c.status!.paused, isFalse);
  });

  test('a new code replaces the old one and is stored; letters are kept', () async {
    final server = FakeServer();
    final storage = MemoryStorage(StoredData(account: await vectorAccount()));
    final c = AppController(storage, httpClient: server.client);
    await c.init();
    await c.openToday();
    await c.rotateLink();
    expect(c.account!.link, 'https://verba-amicorum.test/m/newlinkid123');
    expect(storage.data.account!.id, 'newlinkid123');
    expect(c.letters, hasLength(1));
  });

  test('resetting deletes every letter here and on the server, and changes the code', () async {
    final server = FakeServer()..pending = 3;
    final storage = MemoryStorage(StoredData(account: await vectorAccount()));
    final c = AppController(storage, httpClient: server.client);
    await c.init();
    await c.openToday();
    expect(c.letters, hasLength(1));

    await c.resetMailbox();
    expect(c.letters, isEmpty);
    expect(storage.data.letters, isEmpty);
    expect(c.account!.id, 'resetlinkid1');
    expect(c.status!.pending, 0);
    expect(c.status!.weekCount, 0);
  });

  test('picks up a code changed on another device', () async {
    final server = FakeServer()..linkId = 'changedelsewhere';
    final storage = MemoryStorage(StoredData(account: await vectorAccount()));
    final c = AppController(storage, httpClient: server.client);
    await c.init();
    expect(c.account!.id, 'changedelsewhere');
    expect(storage.data.account!.id, 'changedelsewhere');
  });

  test('formatCode groups a code for reading', () {
    expect(formatCode('abcdefghjkmn'), 'ABCD-EFGH-JKMN');
  });

  test('normalizeServerUrl', () {
    expect(normalizeServerUrl('verba-amicorum.example.workers.dev/'), 'https://verba-amicorum.example.workers.dev');
    expect(normalizeServerUrl('http://localhost:8787'), 'http://localhost:8787');
    expect(normalizeServerUrl('http://example.com'), isNull);
    expect(normalizeServerUrl('  '), isNull);
  });
}
