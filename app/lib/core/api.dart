import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// The server answered with an error (or could not be reached: [status] 0).
class ApiException implements Exception {
  ApiException(this.status, this.code, [this.body = const {}]);

  final int status;
  final String code;
  final Map<String, dynamic> body;

  /// Plain words for the UI.
  String get message => switch (code) {
    'unreachable' => 'Could not reach the server.',
    'bad_invite_code' => 'That invite code is not valid, or it was already used.',
    'unauthorized' => 'This device is no longer signed in to its mailbox.',
    'already_opened_today' => 'You already opened a letter today.',
    'rate_limited' => 'Too many tries. Wait a while and try again.',
    'nothing_waiting' => 'No letters are waiting.',
    _ => 'The server said: $code',
  };

  @override
  String toString() => 'ApiException($status, $code)';
}

class MailboxStatus {
  const MailboxStatus({
    required this.linkId,
    required this.paused,
    required this.capacity,
    required this.weekCount,
    required this.pending,
    required this.openedToday,
    required this.nextOpenAt,
  });

  factory MailboxStatus.fromJson(Map<String, dynamic> j) => MailboxStatus(
    linkId: j['id'] as String,
    paused: j['paused'] as bool? ?? false,
    capacity: j['capacity'] as int,
    weekCount: j['weekCount'] as int,
    pending: j['pending'] as int,
    openedToday: j['openedToday'] as bool,
    nextOpenAt: j['nextOpenAt'] == null
        ? null
        : DateTime.parse(j['nextOpenAt'] as String).toLocal(),
  );

  /// The id in the public link (changes when the owner makes a new link).
  final String linkId;

  /// Whether the owner stopped accepting letters.
  final bool paused;
  final int capacity;
  final int weekCount;
  final int pending;
  final bool openedToday;
  final DateTime? nextOpenAt;

  bool get full => weekCount >= capacity;
}

/// An encrypted letter as stored on the server.
class RemoteLetter {
  const RemoteLetter({
    required this.id,
    required this.epk,
    required this.nonce,
    required this.ct,
    required this.receivedAt,
    required this.openedAt,
  });

  factory RemoteLetter.fromJson(Map<String, dynamic> j) => RemoteLetter(
    id: j['id'] as int,
    epk: j['epk'] as String,
    nonce: j['n'] as String,
    ct: j['ct'] as String,
    receivedAt: DateTime.fromMillisecondsSinceEpoch(j['receivedAt'] as int),
    openedAt: DateTime.fromMillisecondsSinceEpoch(j['openedAt'] as int),
  );

  final int id;
  final String epk;
  final String nonce;
  final String ct;
  final DateTime receivedAt;
  final DateTime openedAt;
}

/// Turns what the user typed into a base URL, or null if unusable.
String? normalizeServerUrl(String input) {
  var s = input.trim();
  if (s.isEmpty) return null;
  if (!s.contains('://')) s = 'https://$s';
  final uri = Uri.tryParse(s);
  if (uri == null || uri.host.isEmpty) return null;
  final local = uri.host == 'localhost' || uri.host == '127.0.0.1';
  if (uri.scheme != 'https' && !(uri.scheme == 'http' && local)) return null;
  return '${uri.scheme}://${uri.authority}';
}

class ApiClient {
  ApiClient(this.baseUrl, {this.token, http.Client? client})
    : _http = client ?? http.Client();

  final String baseUrl;
  final String? token;
  final http.Client _http;

  /// Creates a mailbox on [baseUrl]. Returns its id and secret token.
  static Future<({String id, String token})> register(
    String baseUrl, {
    required String publicKey,
    required String inviteCode,
    http.Client? client,
  }) async {
    final api = ApiClient(baseUrl, client: client);
    final body = await api._send('POST', '/api/mailboxes', {
      'publicKey': publicKey,
      'tzOffset': _tzOffset(),
      'inviteCode': inviteCode,
    });
    return (id: body['id'] as String, token: body['token'] as String);
  }

  Future<MailboxStatus> status() async =>
      MailboxStatus.fromJson(await _send('GET', '/api/me'));

  /// Opens today's letter. Throws [ApiException] `already_opened_today` or
  /// `nothing_waiting` when there is none to open.
  Future<RemoteLetter> openNext() async {
    final body = await _send('POST', '/api/me/open', const {});
    return RemoteLetter.fromJson(body['letter'] as Map<String, dynamic>);
  }

  Future<MailboxStatus> setPaused(bool paused) async =>
      MailboxStatus.fromJson(await _send('POST', '/api/me/pause', {'paused': paused}));

  /// Makes a new public link id; the old link stops working. Returns the new id.
  Future<String> rotateLink() async {
    final body = await _send('POST', '/api/me/rotate-link', const {});
    return body['id'] as String;
  }

  /// Tells the server which look to show on your sending page.
  Future<void> setStyle({
    required String appearance,
    required String accent,
    required String font,
    required String bg,
  }) async =>
      _send('POST', '/api/me/style', {'appearance': appearance, 'accent': accent, 'font': font, 'bg': bg});

  /// Tells the server these letters are saved on this device, so it can delete them.
  Future<void> ack(List<int> ids) async => _send('POST', '/api/me/ack', {'ids': ids});

  /// Deletes every letter and replaces the code and link. Returns the new id.
  Future<String> reset() async {
    final body = await _send('POST', '/api/me/reset', const {});
    return body['id'] as String;
  }

  /// Letters opened but not yet confirmed saved with [ack]. Normally empty.
  Future<List<RemoteLetter>> openedLetters() async {
    final body = await _send('GET', '/api/me/letters');
    return [
      for (final l in body['letters'] as List<dynamic>)
        RemoteLetter.fromJson(l as Map<String, dynamic>),
    ];
  }

  static int _tzOffset() => DateTime.now().timeZoneOffset.inMinutes;

  Future<Map<String, dynamic>> _send(
    String method,
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    final req = http.Request(method, Uri.parse('$baseUrl$path'));
    req.headers['x-tz-offset'] = '${_tzOffset()}';
    if (token != null) req.headers['authorization'] = 'Bearer $token';
    if (body != null) {
      req.headers['content-type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    http.Response res;
    try {
      res = await http.Response.fromStream(
        await _http.send(req).timeout(const Duration(seconds: 15)),
      );
    } on Exception {
      throw ApiException(0, 'unreachable');
    }
    Map<String, dynamic> json = const {};
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic>) json = decoded;
    } on FormatException {
      // Not JSON (e.g. a proxy error page): handled below via the status.
    }
    if (res.statusCode >= 200 && res.statusCode < 300) return json;
    throw ApiException(res.statusCode, json['error'] as String? ?? 'http_${res.statusCode}', json);
  }
}
