import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:verba_amicorum/core/crypto.dart';
import 'package:verba_amicorum/core/storage.dart';

/// A letter made by the website's code for [vectorAccount]'s key (see tools/gen-test-vector.mjs).
final vector =
    jsonDecode(File('test/fixtures/vector.json').readAsStringSync())
        as Map<String, dynamic>;

const goodInvite = 'GOOD-CODE-0001';

Future<Account> vectorAccount() async => Account(
  serverUrl: 'https://verba-amicorum.test',
  id: 'abcdefghjkmn',
  token: 'secret-token',
  keys: await LetterCrypto.fromPrivateKey(
    b64Decode(vector['privateKey'] as String),
  ),
);

/// A tiny in-memory stand-in for the Worker.
class FakeServer {
  FakeServer({DateTime Function()? clock, int letters = 1})
    : _clock = clock ?? DateTime.now {
    addLetters(letters);
  }

  final DateTime Function() _clock;
  bool paused = false;

  /// The server no longer knows this mailbox (every call is refused as unauthorized).
  bool removed = false;

  /// What the app last set as the sending page's look.
  Map<String, dynamic>? style;
  int weekCount = 1;
  int capacity = 7;
  String linkId = 'abcdefghjkmn';
  bool inviteUsed = false;

  /// The letters the server holds (all of them stay until the week is over).
  final List<Map<String, dynamic>> letters = [];
  final List<http.Request> requests = [];
  int _nextId = 1;

  /// Make "this letter was opened" calls fail (the app must tell the server later).
  bool failOpened = false;

  /// Adds [n] letters, one per day starting [fromDay] days from today (like the real server's queue).
  void addLetters(int n, {int fromDay = 0}) {
    final l = vector['letter'] as Map<String, dynamic>;
    final today = _day(_clock());
    for (var i = 0; i < n; i++) {
      letters.add({
        'id': _nextId++,
        'epk': l['epk'],
        'n': l['n'],
        'ct': l['ct'],
        'receivedAt': _clock().millisecondsSinceEpoch,
        'revealDay': today + fromDay + i,
        'openedAt': null,
      });
    }
  }

  static int _day(DateTime t) =>
      ((t.millisecondsSinceEpoch + t.timeZoneOffset.inMilliseconds) /
              Duration.millisecondsPerDay)
          .floor();

  Map<String, dynamic> get _status => {
    'id': linkId,
    'paused': paused,
    'capacity': capacity,
    'weekCount': weekCount,
  };

  MockClient get client => MockClient((req) async {
    requests.add(req);
    final auth = req.headers['authorization'];
    (int, Object) ok(Object body, [int status = 200]) => (status, body);
    (int, Object) fail(int status, String code) => (status, {'error': code});
    final (status, body) = switch ((req.method, req.url.path)) {
      ('POST', '/api/mailboxes') => _register(req),
      _ when auth != 'Bearer secret-token' || removed => fail(
        401,
        'unauthorized',
      ),
      ('GET', '/api/me') => ok(_status),
      ('GET', '/api/me/letters') => ok({'letters': letters}),
      ('POST', '/api/me/opened') => _opened(req),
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
      ('POST', '/api/me/clear-letters') => () {
        letters.clear();
        weekCount = 0;
        return ok({'ok': true});
      }(),
      ('POST', '/api/me/reset') => () {
        linkId = 'resetlinkid1';
        weekCount = 0;
        letters.clear();
        return ok({'id': linkId});
      }(),
      _ => fail(404, 'not_found'),
    };
    return http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );
  });

  (int, Object) _register(http.Request req) {
    final code = (jsonDecode(req.body) as Map)['inviteCode'];
    if (code != goodInvite || inviteUsed) {
      return (403, {'error': 'bad_invite_code'});
    }
    inviteUsed = true;
    return (201, {'id': linkId, 'token': 'secret-token'});
  }

  (int, Object) _opened(http.Request req) {
    if (failOpened) return (500, {'error': 'server_error'});
    final ids = ((jsonDecode(req.body) as Map)['ids'] as List).cast<int>();
    for (final l in letters) {
      if (ids.contains(l['id']) && l['openedAt'] == null) {
        l['openedAt'] = _clock().millisecondsSinceEpoch;
      }
    }
    return (200, {'ok': true});
  }
}
