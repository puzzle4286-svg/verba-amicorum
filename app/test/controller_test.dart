import 'package:flutter_test/flutter_test.dart';
import 'package:postbox/core/api.dart';
import 'package:postbox/core/controller.dart';
import 'package:postbox/core/storage.dart';

import 'support.dart';

void main() {
  test('creating a mailbox registers a public key and stores the account', () async {
    final server = FakeServer();
    final storage = MemoryStorage();
    final c = AppController(storage, httpClient: server.client);
    await c.createMailbox('postbox.test', inviteCode: 'let-me-in');

    expect(c.error, isNull);
    expect(c.account!.link, 'https://postbox.test/m/abcdefghjk');
    expect(storage.data.account!.token, 'secret-token');

    final register = server.requests.first;
    expect(register.url.toString(), 'https://postbox.test/api/mailboxes');
    expect(register.body, contains('"publicKey"'));
    expect(register.body, contains('"inviteCode":"let-me-in"'));
    expect(register.body, isNot(contains('privateKey')), reason: 'the private key never leaves the device');
  });

  test('rejects an unusable server address', () async {
    final c = AppController(MemoryStorage(), httpClient: FakeServer().client);
    await c.createMailbox('http://evil.example');
    expect(c.error, isNotNull);
    expect(c.account, isNull);
  });

  test('opens one letter, decrypts it, and blocks a second', () async {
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

    await c.openToday();
    expect(c.error, ApiException(429, 'already_opened_today').message);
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

  test('forgetting the device clears the account but keeps settings', () async {
    final storage = MemoryStorage(StoredData(account: await vectorAccount()));
    final c = AppController(storage, httpClient: FakeServer().client);
    await c.init();
    await c.forgetDevice();
    expect(storage.data.account, isNull);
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

  test('a new link replaces the old one and is stored', () async {
    final server = FakeServer();
    final storage = MemoryStorage(StoredData(account: await vectorAccount()));
    final c = AppController(storage, httpClient: server.client);
    await c.init();
    await c.rotateLink();
    expect(c.account!.link, 'https://postbox.test/m/newlinkid123');
    expect(storage.data.account!.id, 'newlinkid123');
  });

  test('picks up a link changed on another device', () async {
    final server = FakeServer()..linkId = 'changedelsewhere';
    final storage = MemoryStorage(StoredData(account: await vectorAccount()));
    final c = AppController(storage, httpClient: server.client);
    await c.init();
    expect(c.account!.id, 'changedelsewhere');
    expect(storage.data.account!.id, 'changedelsewhere');
  });

  test('normalizeServerUrl', () {
    expect(normalizeServerUrl('postbox.example.workers.dev/'), 'https://postbox.example.workers.dev');
    expect(normalizeServerUrl('http://localhost:8787'), 'http://localhost:8787');
    expect(normalizeServerUrl('http://example.com'), isNull);
    expect(normalizeServerUrl('  '), isNull);
  });
}
