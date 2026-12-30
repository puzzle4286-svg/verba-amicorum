import 'dart:convert';
import 'dart:io';

import 'package:flutter/painting.dart' show Color;
import 'package:path_provider/path_provider.dart';

import '../theme/app_theme.dart';
import 'crypto.dart';
import '../theme/letter_style.dart';
import 'letter.dart';

/// This device's mailbox. The private key never leaves the device except in
/// a backup code the user copies themselves.
class Account {
  const Account({
    required this.serverUrl,
    required this.id,
    required this.token,
    required this.keys,
  });

  factory Account.fromJson(Map<String, dynamic> j) => Account(
    serverUrl: j['serverUrl'] as String,
    id: j['id'] as String,
    token: j['token'] as String,
    keys: KeyMaterial(
      privateKey: b64Decode(j['privateKey'] as String),
      publicKey: b64Decode(j['publicKey'] as String),
    ),
  );

  final String serverUrl;
  final String id;
  final String token;
  final KeyMaterial keys;

  Account withLinkId(String newId) =>
      Account(serverUrl: serverUrl, id: newId, token: token, keys: keys);

  /// The link people open to write to you.
  String get link => '$serverUrl/m/$id';

  /// The same thing as a short code people can type on the website: ABCD-EFGH-JKMN.
  String get code => formatCode(id);

  Map<String, dynamic> toJson() => {
    'serverUrl': serverUrl,
    'id': id,
    'token': token,
    'privateKey': b64Encode(keys.privateKey),
    'publicKey': b64Encode(keys.publicKey),
  };

  static const _backupPrefix = 'verba1.';

  /// One string that restores this mailbox on another device. Keep it secret.
  String backupCode() =>
      _backupPrefix +
      b64Encode(
        utf8.encode(
          jsonEncode({
            's': serverUrl,
            'i': id,
            't': token,
            'k': b64Encode(keys.privateKey),
          }),
        ),
      );

  static Future<Account> fromBackupCode(String code) async {
    final c = code.trim();
    if (!c.startsWith(_backupPrefix)) {
      throw const FormatException('Not a backup key.');
    }
    final j =
        jsonDecode(utf8.decode(b64Decode(c.substring(_backupPrefix.length))))
            as Map<String, dynamic>;
    final keys = await LetterCrypto.fromPrivateKey(b64Decode(j['k'] as String));
    return Account(
      serverUrl: j['s'] as String,
      id: j['i'] as String,
      token: j['t'] as String,
      keys: keys,
    );
  }
}

/// 'abcdefghjkmn' -> 'ABCD-EFGH-JKMN'.
String formatCode(String id) => id.toUpperCase().replaceAllMapped(
  RegExp(r'(.{4})(?=.)'),
  (m) => '${m[1]}-',
);

/// How big the text on the home screen widget is.
enum WidgetTextSize {
  small('Small', 0.8),
  medium('Medium', 1),
  large('Large', 1.25);

  const WidgetTextSize(this.label, this.scale);
  final String label;
  final double scale;
}

class AppSettings {
  const AppSettings({
    this.appearance = AppearanceMode.dark,
    this.accent = AccentPalette.teal,
    this.style = AppStyle.flat,
    this.letterFont = LetterFont.gentium,
    this.letterBg = LetterBg.oldPaper,
    this.letterInk = LetterInk.auto,
    this.widgetSameLook = true,
    this.widgetFont = LetterFont.gentium,
    this.widgetBg = LetterBg.oldPaper,
    this.widgetInk = LetterInk.auto,
    this.widgetTransparent = false,
    this.widgetLightText = true,
    this.widgetTextSize = WidgetTextSize.medium,
    this.widgetShowName = true,
    this.customBgs = const [],
    this.letterCustom,
    this.widgetCustom,
  });

  factory AppSettings.fromJson(Map<String, dynamic>? j) {
    T pick<T extends Enum>(List<T> values, Object? name, T fallback) {
      for (final v in values) {
        if (v.name == name) return v;
      }
      return fallback;
    }

    return AppSettings(
      appearance: pick(
        AppearanceMode.values,
        j?['appearance'],
        AppearanceMode.dark,
      ),
      accent: pick(AccentPalette.values, j?['accent'], AccentPalette.teal),
      style: pick(AppStyle.values, j?['style'], AppStyle.flat),
      letterFont: pick(LetterFont.values, j?['letterFont'], LetterFont.gentium),
      letterBg: pick(LetterBg.values, j?['letterBg'], LetterBg.oldPaper),
      letterInk: pick(LetterInk.values, j?['letterInk'], LetterInk.auto),
      widgetSameLook: j?['widgetSameLook'] as bool? ?? true,
      widgetFont: pick(LetterFont.values, j?['widgetFont'], LetterFont.gentium),
      widgetBg: pick(LetterBg.values, j?['widgetBg'], LetterBg.oldPaper),
      widgetInk: pick(LetterInk.values, j?['widgetInk'], LetterInk.auto),
      widgetTransparent: j?['widgetTransparent'] as bool? ?? false,
      widgetLightText: j?['widgetLightText'] as bool? ?? true,
      widgetTextSize: pick(
        WidgetTextSize.values,
        j?['widgetTextSize'],
        WidgetTextSize.medium,
      ),
      widgetShowName: j?['widgetShowName'] as bool? ?? true,
      customBgs: [
        for (final b in (j?['customBgs'] as List<dynamic>? ?? const []))
          CustomBg.fromJson(b as Map<String, dynamic>),
      ],
      letterCustom: j?['letterCustom'] as String?,
      widgetCustom: j?['widgetCustom'] as String?,
    );
  }

  final AppearanceMode appearance;
  final AccentPalette accent;
  final AppStyle style;
  final LetterFont letterFont;
  final LetterBg letterBg;
  final LetterInk letterInk;

  /// Backgrounds the user uploaded. Their pictures are only on this device.
  final List<CustomBg> customBgs;

  /// The id of the custom background in use for letters / the widget, if one is chosen.
  final String? letterCustom;
  final String? widgetCustom;

  CustomBg? _custom(String? id) {
    for (final b in customBgs) {
      if (b.id == id) return b;
    }
    return null;
  }

  /// The custom background the letters use, or null for [letterBg].
  CustomBg? get letterCustomBg => _custom(letterCustom);

  /// The colour letter text is drawn in.
  Color get inkColor =>
      letterInk.on(letterBg, Color(accent.seed), custom: letterCustomBg);

  /// Home screen widget (Android). Font and background follow the letters unless [widgetSameLook] is off.
  final bool widgetSameLook;
  final LetterFont widgetFont;
  final LetterBg widgetBg;
  final LetterInk widgetInk;
  final bool widgetTransparent;

  /// Text colour on a transparent widget: light or dark.
  final bool widgetLightText;
  final WidgetTextSize widgetTextSize;
  final bool widgetShowName;

  LetterFont get effectiveWidgetFont =>
      widgetSameLook ? letterFont : widgetFont;

  /// Text colour on the widget's paper.
  Color get effectiveWidgetInk => widgetSameLook
      ? inkColor
      : widgetInk.on(
          widgetBg,
          Color(accent.seed),
          custom: _custom(widgetCustom),
        );
  LetterBg get effectiveWidgetBg => widgetSameLook ? letterBg : widgetBg;
  CustomBg? get effectiveWidgetCustom =>
      widgetSameLook ? letterCustomBg : _custom(widgetCustom);

  AppSettings copyWith({
    AppearanceMode? appearance,
    AccentPalette? accent,
    AppStyle? style,
    LetterFont? letterFont,
    LetterBg? letterBg,
    LetterInk? letterInk,
    bool? widgetSameLook,
    LetterFont? widgetFont,
    LetterBg? widgetBg,
    LetterInk? widgetInk,
    bool? widgetTransparent,
    bool? widgetLightText,
    WidgetTextSize? widgetTextSize,
    bool? widgetShowName,
    List<CustomBg>? customBgs,
    String? letterCustom,
    String? widgetCustom,
  }) => AppSettings(
    appearance: appearance ?? this.appearance,
    accent: accent ?? this.accent,
    style: style ?? this.style,
    letterFont: letterFont ?? this.letterFont,
    letterBg: letterBg ?? this.letterBg,
    letterInk: letterInk ?? this.letterInk,
    widgetSameLook: widgetSameLook ?? this.widgetSameLook,
    widgetFont: widgetFont ?? this.widgetFont,
    widgetBg: widgetBg ?? this.widgetBg,
    widgetInk: widgetInk ?? this.widgetInk,
    widgetTransparent: widgetTransparent ?? this.widgetTransparent,
    widgetLightText: widgetLightText ?? this.widgetLightText,
    widgetTextSize: widgetTextSize ?? this.widgetTextSize,
    widgetShowName: widgetShowName ?? this.widgetShowName,
    customBgs: customBgs ?? this.customBgs,
    // null keeps the choice; '' clears it (back to a built-in background).
    letterCustom: letterCustom == null
        ? this.letterCustom
        : (letterCustom.isEmpty ? null : letterCustom),
    widgetCustom: widgetCustom == null
        ? this.widgetCustom
        : (widgetCustom.isEmpty ? null : widgetCustom),
  );

  /// What the sending website shows: appearance, accent, letter font and background.
  /// Compared with what the server was last told, to know when to send it again.
  String get siteLook =>
      '${appearance.name}|${accent.name}|${letterFont.name}|$siteBg|${letterInk.name}';

  /// The website never shows an uploaded picture: with one chosen it gets the default paper.
  String get siteBg => letterCustomBg == null
      ? letterBg.name
      : const AppSettings().letterBg.name;

  Map<String, dynamic> toJson() => {
    'appearance': appearance.name,
    'accent': accent.name,
    'style': style.name,
    'letterFont': letterFont.name,
    'letterBg': letterBg.name,
    'letterInk': letterInk.name,
    'widgetSameLook': widgetSameLook,
    'widgetFont': widgetFont.name,
    'widgetBg': widgetBg.name,
    'widgetInk': widgetInk.name,
    'widgetTransparent': widgetTransparent,
    'widgetLightText': widgetLightText,
    'widgetTextSize': widgetTextSize.name,
    'widgetShowName': widgetShowName,
    'customBgs': [for (final b in customBgs) b.toJson()],
    'letterCustom': letterCustom,
    'widgetCustom': widgetCustom,
  };
}

/// Everything persisted on this device.
class StoredData {
  const StoredData({
    this.account,
    this.settings = const AppSettings(),
    this.letters = const [],
    this.sentLook,
    this.fetchedDay,
    this.clearedIds = const [],
  });

  final Account? account;

  /// Letters the user deleted from this device that the server still holds; not downloaded again.
  final List<int> clearedIds;

  /// The day (days since 1970) the letters were last asked for from the server.
  final int? fetchedDay;

  /// The [AppSettings.siteLook] the server last accepted; null if it never has.
  final String? sentLook;
  final AppSettings settings;

  /// Opened letters, newest first. They live only here.
  final List<Letter> letters;
}

abstract class Storage {
  Future<StoredData> load();
  Future<void> save(StoredData data);

  /// The picture (PNG) of a custom background. Kept on this device only.
  Future<List<int>?> loadBgImage(String id);
  Future<void> saveBgImage(String id, List<int> png);
  Future<void> deleteBgImage(String id);
}

class MemoryStorage implements Storage {
  MemoryStorage([this.data = const StoredData()]);

  StoredData data;

  @override
  Future<StoredData> load() async => data;

  @override
  Future<void> save(StoredData d) async => data = d;

  final Map<String, List<int>> images = {};

  @override
  Future<List<int>?> loadBgImage(String id) async => images[id];

  @override
  Future<void> saveBgImage(String id, List<int> png) async => images[id] = png;

  @override
  Future<void> deleteBgImage(String id) async => images.remove(id);
}

/// A JSON file in the app's support folder, readable only by the user.
class FileStorage implements Storage {
  FileStorage({this.fileName = 'verba-amicorum.json'});

  final String fileName;

  Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    return File('${dir.path}/$fileName');
  }

  Future<File> _image(String id) async {
    final dir = await getApplicationSupportDirectory();
    final safe = id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '');
    return File('${dir.path}/backgrounds/$safe.png');
  }

  @override
  Future<List<int>?> loadBgImage(String id) async {
    try {
      final f = await _image(id);
      return await f.exists() ? await f.readAsBytes() : null;
    } on Object {
      return null;
    }
  }

  @override
  Future<void> saveBgImage(String id, List<int> png) async {
    final f = await _image(id);
    await f.parent.create(recursive: true);
    await f.writeAsBytes(png, flush: true);
  }

  @override
  Future<void> deleteBgImage(String id) async {
    try {
      final f = await _image(id);
      if (await f.exists()) await f.delete();
    } on Object {
      // Already gone.
    }
  }

  @override
  Future<StoredData> load() async {
    try {
      final f = await _file();
      if (!await f.exists()) return const StoredData();
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      return StoredData(
        account: j['account'] == null
            ? null
            : Account.fromJson(j['account'] as Map<String, dynamic>),
        settings: AppSettings.fromJson(j['settings'] as Map<String, dynamic>?),
        sentLook: j['sentLook'] as String?,
        fetchedDay: j['fetchedDay'] as int?,
        clearedIds: [
          for (final i in (j['clearedIds'] as List<dynamic>? ?? const []))
            i as int,
        ],
        letters: [
          for (final l in (j['letters'] as List<dynamic>? ?? const []))
            Letter.fromJson(l as Map<String, dynamic>),
        ],
      );
    } on Object {
      // Keep an unreadable file instead of overwriting it on the next save.
      try {
        final f = await _file();
        if (await f.exists()) await f.rename('${f.path}.corrupt');
      } on Object {
        // Nothing more we can do.
      }
      return const StoredData();
    }
  }

  @override
  Future<void> save(StoredData data) async {
    final f = await _file();
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(
      jsonEncode({
        'account': data.account?.toJson(),
        'settings': data.settings.toJson(),
        'sentLook': data.sentLook,
        'fetchedDay': data.fetchedDay,
        'clearedIds': data.clearedIds,
        'letters': [for (final l in data.letters) l.toJson()],
      }),
    );
    // The app's own folder on Android is already private to the app.
    if (!Platform.isWindows && !Platform.isAndroid) {
      await Process.run('chmod', ['600', tmp.path]);
    }
    await tmp.rename(f.path);
  }
}
