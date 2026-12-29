import 'dart:convert';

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
      appearance: pick(AppearanceMode.values, AppearanceMode.dark, m['appearance']),
      accent: pick(AccentPalette.values, AccentPalette.teal, m['accent']),
      font: pick(LetterFont.values, LetterFont.gentium, m['font']),
      bg: pick(LetterBg.values, LetterBg.oldPaper, m['bg']),
    );
  }

  final AppearanceMode appearance;
  final AccentPalette accent;
  final LetterFont font;
  final LetterBg bg;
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
    resetsAt: j['resetsAt'] == null ? null : DateTime.parse(j['resetsAt'] as String).toLocal(),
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
  SiteApi(this.baseUrl, {http.Client? client}) : _http = client ?? http.Client();

  final String baseUrl;
  final http.Client _http;

  Future<MailboxInfo> info(String id) async => MailboxInfo.fromJson(await _send('GET', '/api/m/$id'));

  Future<void> send(String id, Map<String, Object> letter, String captcha) =>
      _send('POST', '/api/m/$id/letters', {...letter, 'captcha': captcha});

  Future<Map<String, dynamic>> _send(String method, String path, [Map<String, Object>? body]) async {
    final req = http.Request(method, Uri.parse('$baseUrl$path'));
    if (body != null) {
      req.headers['content-type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    http.Response res;
    try {
      res = await http.Response.fromStream(await _http.send(req).timeout(const Duration(seconds: 20)));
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
    throw SiteException(res.statusCode, json['error'] as String? ?? 'http_${res.statusCode}', json);
  }
}
