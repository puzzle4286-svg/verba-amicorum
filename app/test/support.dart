import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:postbox/core/crypto.dart';
import 'package:postbox/core/storage.dart';

/// A letter made by the website's code for [vectorKeys] (see tools/gen-test-vector.mjs).
final vector = jsonDecode(File('test/fixtures/vector.json').readAsStringSync()) as Map<String, dynamic>;

Future<Account> vectorAccount() async => Account(
  serverUrl: 'https://postbox.test',
  id: 'abcdefghjk',
  token: 'secret-token',
  keys: await LetterCrypto.fromPrivateKey(b64Decode(vector['privateKey'] as String)),
);

/// A tiny in-memory stand-in for the Worker.
class FakeServer {
  int pending = 1;
  bool paused = false;
  String linkId = 'abcdefghjk';
  bool openedToday = false;
  int weekCount = 1;
  int capacity = 7;
  final List<Map<String, dynamic>> opened = [];
  final List<http.Request> requests = [];

  MockClient get client => MockClient((req) async {
    requests.add(req);
    final auth = req.headers['authorization'];
    Map<String, dynamic> ok(Object body, [int status = 200]) => {'s': status, 'b': body};
    final r = switch ((req.method, req.url.path)) {
      ('POST', '/api/mailboxes') => ok({'id': 'abcdefghjk', 'token': 'secret-token'}, 201),
      _ when auth != 'Bearer secret-token' => {'s': 401, 'b': {'error': 'unauthorized'}},
      ('GET', '/api/me') => ok({
        'id': linkId,
        'paused': paused,
        'capacity': capacity,
        'weekCount': weekCount,
        'pending': pending,
        'openedToday': openedToday,
        'nextOpenAt': openedToday ? '2099-01-01T00:00:00.000Z' : null,
      }),
      ('POST', '/api/me/pause') => () {
        paused = (jsonDecode(req.body) as Map)['paused'] as bool;
        return ok({
          'id': linkId, 'paused': paused, 'capacity': capacity, 'weekCount': weekCount,
          'pending': pending, 'openedToday': openedToday, 'nextOpenAt': null,
        });
      }(),
      ('POST', '/api/me/rotate-link') => () {
        linkId = 'newlinkid123';
        return ok({'id': linkId});
      }(),
      ('GET', '/api/me/letters') => ok({'letters': opened.reversed.toList()}),
      ('POST', '/api/me/open') => _open(),
      _ => {'s': 404, 'b': {'error': 'not_found'}},
    };
    return http.Response(jsonEncode(r['b']), r['s'] as int, headers: {'content-type': 'application/json'});
  });

  Map<String, dynamic> _open() {
    if (openedToday) return {'s': 429, 'b': {'error': 'already_opened_today'}};
    if (pending == 0) return {'s': 404, 'b': {'error': 'nothing_waiting'}};
    pending--;
    openedToday = true;
    final l = vector['letter'] as Map<String, dynamic>;
    final now = DateTime.now().millisecondsSinceEpoch;
    final letter = {'id': 1, 'epk': l['epk'], 'n': l['n'], 'ct': l['ct'], 'receivedAt': now, 'openedAt': now};
    opened.add(letter);
    return {'s': 200, 'b': {'letter': letter}};
  }
}
