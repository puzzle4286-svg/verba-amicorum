import 'dart:convert';

import 'package:flutter/painting.dart' show Color;

import 'package:http/http.dart' as http;

import '../theme/app_theme.dart';
import '../theme/letter_style.dart';

/// The server refused, or could not be reached ([status] 0).
class SiteException implements Exception {
  SiteException(this.status, this.code, [this.body = const {}]);

  final int status;
  final String code;
  final Map<String, dynamic> body;

  @override
  String toString() => 'SiteException($status, $code)';
}

/// How the owner wants their page to look. Anything unknown falls back to the app's defaults.
class SiteLook {
  const SiteLook({
    this.appearance = AppearanceMode.dark,
    this.accent = AccentPalette.teal,
    this.font = LetterFont.gentium,
    this.bg = LetterBg.oldPaper,
    this.inkMode = LetterInk.auto,
  });

  factory SiteLook.fromJson(Object? j) {
    final m = j is Map ? j : const {};
    T pick<T extends Enum>(List<T> values, T fallback, Object? name) {
      for (final v in values) {
        if (v.name == name) return v;
      }
      return fallback;
    }

    return SiteLook(
      appearance: pick(
        AppearanceMode.values,
        AppearanceMode.dark,
        m['appearance'],
      ),
      accent: pick(AccentPalette.values, AccentPalette.teal, m['accent']),
      font: pick(LetterFont.values, LetterFont.gentium, m['font']),
      bg: pick(LetterBg.values, LetterBg.oldPaper, m['bg']),
      inkMode: pick(LetterInk.values, LetterInk.auto, m['ink']),
    );
  }

  final AppearanceMode appearance;
  final AccentPalette accent;
  final LetterFont font;
  final LetterBg bg;
  final LetterInk inkMode;

  /// Letter text colour, the same as in the owner's app.
  Color get ink => inkMode.on(bg, Color(accent.seed));
  Color get inkSoft => softInk(ink);
}

/// What the server tells a visitor about a mailbox.
class MailboxInfo {
  const MailboxInfo({
    required this.publicKey,
    required this.paused,
    required this.full,
    required this.count,
    required this.capacity,
    required this.resetsAt,
    required this.look,
    required this.turnstileSiteKey,
  });

  factory MailboxInfo.fromJson(Map<String, dynamic> j) => MailboxInfo(
    publicKey: j['publicKey'] as String,
    paused: j['paused'] as bool? ?? false,
    full: j['full'] as bool? ?? false,
    count: j['count'] as int,
    capacity: j['capacity'] as int,
    resetsAt: j['resetsAt'] == null
        ? null
        : DateTime.parse(j['resetsAt'] as String).toLocal(),
    look: SiteLook.fromJson(j['style']),
    turnstileSiteKey: j['turnstileSiteKey'] as String?,
  );

  /// The same mailbox after one more letter was sent to it.
  MailboxInfo afterOne() => MailboxInfo(
    publicKey: publicKey,
    paused: paused,
    full: count + 1 >= capacity,
    count: count + 1,
    capacity: capacity,
    resetsAt: resetsAt,
    look: look,
    turnstileSiteKey: turnstileSiteKey,
  );

  final String publicKey;
  final bool paused;
  final bool full;
  final int count;
  final int capacity;
  final DateTime? resetsAt;
  final SiteLook look;
  final String? turnstileSiteKey;
}

/// The sending website's side of the API (see docs/PROTOCOL.md).
class SiteApi {
  SiteApi(this.baseUrl, {http.Client? client})
    : _http = client ?? http.Client();

  final String baseUrl;
  final http.Client _http;

  Future<MailboxInfo> info(String id) async =>
      MailboxInfo.fromJson(await _send('GET', '/api/m/$id'));

  Future<void> send(String id, Map<String, Object> letter, String captcha) =>
      _send('POST', '/api/m/$id/letters', {...letter, 'captcha': captcha});

  /// The server owner's overview (needs the admin token; see docs/SERVER.md).
  Future<List<AdminMailbox>> adminMailboxes(String token) async {
    final body = await _send('GET', '/api/admin/mailboxes', null, token);
    return [
      for (final m in body['mailboxes'] as List<dynamic>)
        AdminMailbox.fromJson(m as Map<String, dynamic>),
    ];
  }

  Future<List<AdminInvite>> adminInvites(String token) async {
    final body = await _send('GET', '/api/admin/invites', null, token);
    return [
      for (final i in body['invites'] as List<dynamic>)
        AdminInvite.fromJson(i as Map<String, dynamic>),
    ];
  }

  /// Makes [count] new one-use codes that last [days] days. Returns them.
  Future<List<String>> adminCreateInvites(
    String token, {
    required int count,
    required int days,
  }) async {
    final body = await _send('POST', '/api/admin/invites', {
      'count': count,
      'days': days,
    }, token);
    return (body['codes'] as List<dynamic>).cast<String>();
  }

  Future<void> adminSetGivenOut(String token, int id, bool givenOut) => _send(
    'POST',
    '/api/admin/invites/$id/given',
    {'givenOut': givenOut},
    token,
  );

  Future<void> adminDeleteInvite(String token, int id) =>
      _send('DELETE', '/api/admin/invites/$id', null, token);

  Future<void> adminDelete(String token, String id) =>
      _send('DELETE', '/api/admin/mailboxes/$id', null, token);

  Future<Map<String, dynamic>> _send(
    String method,
    String path, [
    Map<String, Object>? body,
    String? adminToken,
  ]) async {
    final req = http.Request(method, Uri.parse('$baseUrl$path'));
    if (adminToken != null) req.headers['authorization'] = 'Bearer $adminToken';
    if (body != null || method != 'GET') {
      req.headers['content-type'] = 'application/json';
      req.body = jsonEncode(body ?? const {});
    }
    http.Response res;
    try {
      res = await http.Response.fromStream(
        await _http.send(req).timeout(const Duration(seconds: 20)),
      );
    } on Exception {
      throw SiteException(0, 'unreachable');
    }
    var json = const <String, dynamic>{};
    try {
      final d = jsonDecode(res.body);
      if (d is Map<String, dynamic>) json = d;
    } on FormatException {
      // Not JSON: handled through the status below.
    }
    if (res.statusCode >= 200 && res.statusCode < 300) return json;
    throw SiteException(
      res.statusCode,
      json['error'] as String? ?? 'http_${res.statusCode}',
      json,
    );
  }
}

/// One mailbox as the server owner sees it: when it was last used and what it holds, all encrypted.
class AdminMailbox {
  const AdminMailbox({
    required this.id,
    required this.createdAt,
    required this.lastSeenAt,
    required this.paused,
    required this.letters,
  });

  factory AdminMailbox.fromJson(Map<String, dynamic> j) => AdminMailbox(
    id: j['id'] as String,
    createdAt: DateTime.fromMillisecondsSinceEpoch(j['createdAt'] as int),
    lastSeenAt: j['lastSeenAt'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(j['lastSeenAt'] as int),
    paused: j['paused'] as bool,
    letters: [
      for (final l in j['letters'] as List<dynamic>)
        AdminLetter.fromJson(l as Map<String, dynamic>),
    ],
  );

  final String id;
  final DateTime createdAt;

  /// Null if the app never checked in.
  final DateTime? lastSeenAt;
  final bool paused;
  final List<AdminLetter> letters;
}

class AdminLetter {
  const AdminLetter({
    required this.receivedAt,
    required this.openedAt,
    required this.encrypted,
  });

  factory AdminLetter.fromJson(Map<String, dynamic> j) => AdminLetter(
    receivedAt: DateTime.fromMillisecondsSinceEpoch(j['receivedAt'] as int),
    openedAt: j['openedAt'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(j['openedAt'] as int),
    encrypted: j['encrypted'] as String,
  );

  final DateTime receivedAt;
  final DateTime? openedAt;
  final String encrypted;
}

/// A one-use code for creating a mailbox.
class AdminInvite {
  const AdminInvite({
    required this.id,
    required this.code,
    required this.createdAt,
    required this.expiresAt,
    required this.givenOut,
    required this.usedAt,
  });

  factory AdminInvite.fromJson(Map<String, dynamic> j) => AdminInvite(
    id: j['id'] as int,
    code: j['code'] as String?,
    createdAt: j['createdAt'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(j['createdAt'] as int),
    expiresAt: DateTime.fromMillisecondsSinceEpoch(j['expiresAt'] as int),
    givenOut: j['givenOut'] as bool,
    usedAt: j['usedAt'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(j['usedAt'] as int),
  );

  final int id;

  /// Null once used, or if it was made before codes were kept.
  final String? code;
  final DateTime? createdAt;
  final DateTime expiresAt;

  /// Whether you handed it to someone (your own note; the server does not check).
  final bool givenOut;

  /// When the code was used to create a mailbox.
  final DateTime? usedAt;
}
