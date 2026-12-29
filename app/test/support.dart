import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:verba_amicorum/core/crypto.dart';
import 'package:verba_amicorum/core/storage.dart';

/// A letter made by the website's code for [vectorAccount]'s key (see tools/gen-test-vector.mjs).
final vector = jsonDecode(File('test/fixtures/vector.json').readAsStringSync()) as Map<String, dynamic>;

const goodInvite = 'GOOD-CODE-0001';

Future<Account> vectorAccount() async => Account(
  serverUrl: 'https://verba-amicorum.test',
  id: 'abcdefghjkmn',
  token: 'secret-token',
  keys: await LetterCrypto.fromPrivateKey(b64Decode(vector['privateKey'] as String)),
);

/// A tiny in-memory stand-in for the Worker.
class FakeServer {
  int pending = 1;
  bool paused = false;

  /// What the app last set as the sending page's look.
  Map<String, dynamic>? style;
  bool openedToday = false;
  int weekCount = 1;
  int capacity = 7;
  String linkId = 'abcdefghjkmn';
  bool inviteUsed = false;

  /// Opened letters the app has not confirmed yet.
  final List<Map<String, dynamic>> opened = [];
  final List<http.Request> requests = [];

  /// Make the server forget to delete (simulates the confirm call failing).
  bool failAck = false;

  Map<String, dynamic> get _status => {
    'id': linkId,
    'paused': paused,
    'capacity': capacity,
    'weekCount': weekCount,
    'pending': pending,
    'openedToday': openedToday,
    'nextOpenAt': openedToday ? '2099-01-01T00:00:00.000Z' : null,
  };

  MockClient get client => MockClient((req) async {
    requests.add(req);
    final auth = req.headers['authorization'];
    (int, Object) ok(Object body, [int status = 200]) => (status, body);
    (int, Object) fail(int status, String code) => (status, {'error': code});
    final (status, body) = switch ((req.method, req.url.path)) {
      ('POST', '/api/mailboxes') => _register(req),
      _ when auth != 'Bearer secret-token' => fail(401, 'unauthorized'),
      ('GET', '/api/me') => ok(_status),
      ('GET', '/api/me/letters') => ok({'letters': opened}),
      ('POST', '/api/me/open') => _open(),
      ('POST', '/api/me/ack') => _ack(req),
      ('POST', '/api/me/style') => () {
        style = jsonDecode(req.body) as Map<String, dynamic>;
        return ok({'ok': true});
      }(),
      ('POST', '/api/me/pause') => () {
        paused = (jsonDecode(req.body) as Map)['paused'] as bool;
        return ok(_status);
      }(),
      ('POST', '/api/me/rotate-link') => () {
        linkId = 'newlinkid123';
        return ok({'id': linkId});
      }(),
      ('POST', '/api/me/reset') => () {
        linkId = 'resetlinkid1';
        pending = 0;
        weekCount = 0;
        opened.clear();
        return ok({'id': linkId});
      }(),
      _ => fail(404, 'not_found'),
    };
    return http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});
  });

  (int, Object) _register(http.Request req) {
    final code = (jsonDecode(req.body) as Map)['inviteCode'];
    if (code != goodInvite || inviteUsed) return (403, {'error': 'bad_invite_code'});
    inviteUsed = true;
    return (201, {'id': linkId, 'token': 'secret-token'});
  }

  (int, Object) _open() {
    if (openedToday) return (429, {'error': 'already_opened_today'});
    if (pending == 0) return (404, {'error': 'nothing_waiting'});
    pending--;
    openedToday = true;
    final l = vector['letter'] as Map<String, dynamic>;
    final now = DateTime.now().millisecondsSinceEpoch;
    final letter = {'id': 1, 'epk': l['epk'], 'n': l['n'], 'ct': l['ct'], 'receivedAt': now, 'openedAt': now};
    opened.add(letter);
    return (200, {'letter': letter});
  }

  (int, Object) _ack(http.Request req) {
    if (failAck) return (500, {'error': 'server_error'});
    final ids = ((jsonDecode(req.body) as Map)['ids'] as List).cast<int>();
    opened.removeWhere((l) => ids.contains(l['id']));
    return (200, {'ok': true});
  }
}
