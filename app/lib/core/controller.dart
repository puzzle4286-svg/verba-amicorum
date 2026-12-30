import 'dart:async';
import 'dart:io' show Platform, Process, ProcessStartMode, exit;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../theme/app_theme.dart';
import '../theme/letter_style.dart';
import 'api.dart';
import 'crypto.dart';
import 'export.dart';
import 'letter.dart';
import 'storage.dart';
import 'updater.dart';
import 'version.dart';

export 'letter.dart';

/// App state: the account, what the server says, and the letters saved on this device.
class AppController extends ChangeNotifier {
  AppController(
    this._storage, {
    this._httpClient,
    DateTime Function()? clock,
    this.updater,
    Future<void> Function(String exe)? restart,
  }) : _clock = clock ?? DateTime.now,
       _restart = restart ?? _startAndExit;

  static Future<void> _startAndExit(String exe) async {
    await Process.start(exe, const [], mode: ProcessStartMode.detached);
    exit(0);
  }

  /// Null in tests and the Dev app: nothing is looked up or replaced.
  final Updater? updater;
  final Future<void> Function(String exe) _restart;

  /// A newer release, once one is found.
  UpdateInfo? update;
  bool updating = false;

  final Storage _storage;
  final http.Client? _httpClient;
  final DateTime Function() _clock;

  Account? account;

  /// The look the server was last told about (see [syncLook]).
  String? _sentLook;

  /// The day the letters were last asked for from the server.
  int? _fetchedDay;

  /// Server letters deleted from this device on purpose: not downloaded again.
  Set<int> _cleared = {};
  AppSettings settings = const AppSettings();
  MailboxStatus? status;

  /// Opened letters, newest first. Stored on this device only.
  List<Letter> letters = const [];
  bool busy = false;

  /// Last problem worth showing; the UI shows it once and calls [clearError].
  String? error;

  Timer? _poll;

  ApiClient get _api =>
      ApiClient(account!.serverUrl, token: account!.token, client: _httpClient);

  /// Loads what is saved on this device. With [fetch] off it stops there: no update check, no
  /// server contact (used to redraw the widget quickly).
  Future<void> init({bool fetch = true}) async {
    final data = await _storage.load();
    account = data.account;
    settings = data.settings;
    _sentLook = data.sentLook;
    _fetchedDay = data.fetchedDay;
    _cleared = {...data.clearedIds};
    letters = _sorted(data.letters);
    await _loadBgImages();
    notifyListeners();
    if (!fetch) return;
    final u = updater;
    if (u != null && u.canCheck) {
      if (u.canSelfUpdate) unawaited(u.cleanUp());
      unawaited(checkForUpdate(silent: true));
    }
    if (account != null) {
      await refresh(manual: false);
      _startPolling();
      // Catches a change the server missed last time (offline, or closed too fast).
      unawaited(syncLook());
    }
  }

  /// Sends the theme, accent, letter font and background to the server when they changed since
  /// the server last got them, so the sending website looks like this app. Quiet on failure:
  /// it is tried again at the next start.
  Future<void> syncLook() async {
    final look = settings.siteLook;
    if (account == null || look == _sentLook) return;
    try {
      await _api.setStyle(
        appearance: settings.appearance.name,
        accent: settings.accent.name,
        font: settings.letterFont.name,
        bg: settings.siteBg,
        ink: settings.letterInk.name,
      );
      _sentLook = look;
      await _persist();
    } on Object {
      // Not worth a message: the next start tries again.
    }
  }

  /// Looks for a newer release. [silent] hides "no update" and network errors.
  Future<void> checkForUpdate({bool silent = false}) async {
    final u = updater;
    if (u == null || !u.canCheck) return;
    try {
      update = await u.check(appVersion);
      if (update == null && !silent) {
        error = 'You have the latest version ($appVersion).';
      }
    } on Object catch (e) {
      if (!silent) error = 'Could not check for updates: $e';
    }
    notifyListeners();
  }

  /// Downloads the update, swaps it in (your data is not touched) and restarts the app.
  Future<void> installUpdate() async {
    final u = updater, info = update;
    if (u == null || info == null || updating) return;
    updating = true;
    notifyListeners();
    try {
      final exe = await u.install(info);
      await _restart(exe);
    } on Object catch (e) {
      error = 'Update failed: $e';
    } finally {
      updating = false;
      notifyListeners();
    }
  }

  /// Saves every opened letter and the settings as a CSV in the Downloads folder.
  /// Returns the file's path, or null if it failed (the error is shown).
  Future<String?> exportCsv() async {
    try {
      final now = _clock();
      if (Platform.isAndroid || Platform.isIOS) {
        // Phones have no Downloads folder to write to: hand the file to the share sheet (save to Files, Drive, ...).
        final f = await writeExport(
          buildExportCsv(letters: letters, settings: settings, now: now),
          now: now,
          dir: await getTemporaryDirectory(),
        );
        await SharePlus.instance.share(ShareParams(files: [XFile(f.path)]));
        return null;
      }
      final f = await writeExport(
        buildExportCsv(letters: letters, settings: settings, now: now),
        now: now,
      );
      return f.path;
    } on Object catch (e) {
      error = 'Could not export: $e';
      notifyListeners();
      return null;
    }
  }

  void _startPolling() {
    _poll?.cancel();
    // Letters come in a batch a week ahead, so the server is only asked when today's is missing.
    _poll = Timer.periodic(const Duration(minutes: 5), (_) {
      if (_needsLetters) refresh(manual: false);
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  void clearError() => error = null;

  Future<void> _persist() => _storage.save(
    StoredData(
      account: account,
      settings: settings,
      letters: letters,
      sentLook: _sentLook,
      fetchedDay: _fetchedDay,
      clearedIds: _cleared.toList(),
    ),
  );

  /// Newest first: by when it was opened, then by when it arrived.
  static List<Letter> _sorted(Iterable<Letter> all) => [...all]
    ..sort((a, b) {
      final byOpen = (b.openedAt ?? b.receivedAt).compareTo(
        a.openedAt ?? a.receivedAt,
      );
      return byOpen != 0 ? byOpen : b.id.compareTo(a.id);
    });

  /// The letter opened today, if any.
  Letter? get today {
    final now = _clock();
    for (final l in letters) {
      final d = l.openedAt;
      if (d != null &&
          d.year == now.year &&
          d.month == now.month &&
          d.day == now.day) {
        return l;
      }
    }
    return null;
  }

  /// Letters downloaded but not opened yet, in the order they open (one a day).
  List<Letter> get waiting =>
      [
        for (final l in letters)
          if (!l.opened) l,
      ]..sort((a, b) {
        final byDay = a.revealDay.compareTo(b.revealDay);
        return byDay != 0 ? byDay : a.id.compareTo(b.id);
      });

  /// The letter you may open today: the first waiting one whose day has come.
  Letter? get nextDue {
    final day = dayIndexOf(_clock());
    for (final l in waiting) {
      if (l.revealDay <= day) return l;
    }
    return null;
  }

  Future<void> _guard(Future<void> Function() body) async {
    if (busy) return;
    busy = true;
    notifyListeners();
    try {
      await body();
    } on ApiException catch (e) {
      if (e.status == 401 && account != null) {
        // The server no longer knows this mailbox: removed for inactivity, or by the server owner.
        mailboxRemoved = true;
        _poll?.cancel();
      } else {
        error = e.message;
      }
    } on Object catch (e) {
      error = 'Could not complete that: $e';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Creates your mailbox on [serverInput] with a fresh key pair and a one-time [inviteCode].
  Future<void> createMailbox(
    String serverInput, {
    required String inviteCode,
  }) => _guard(() async {
    final server = normalizeServerUrl(serverInput);
    if (server == null) {
      error =
          'Enter a server address like https://verba-amicorum.example.workers.dev';
      return;
    }
    if (inviteCode.trim().isEmpty) {
      error = 'Enter the invite code you were given.';
      return;
    }
    final keys = await LetterCrypto.generateKeyPair();
    final reg = await ApiClient.register(
      server,
      publicKey: b64Encode(keys.publicKey),
      inviteCode: inviteCode.trim(),
      client: _httpClient,
    );
    await _adopt(
      Account(serverUrl: server, id: reg.id, token: reg.token, keys: keys),
    );
  });

  /// Restores a mailbox from a backup code. Letters already opened are not part of it:
  /// they were saved on the old device only.
  Future<void> restore(String code) => _guard(() async {
    final Account restored;
    try {
      restored = await Account.fromBackupCode(code);
    } on Object {
      error = 'That backup key is not valid.';
      return;
    }
    await _adopt(restored);
  });

  Future<void> _adopt(Account a) async {
    account = a;
    status = null;
    _fetchedDay = null;
    letters = const [];
    await _persist();
    _startPolling();
    await _load();
  }

  /// True when the server should be asked for letters: nothing is open for today yet and it has not
  /// been asked today. A week's letters arrive in one batch, so this is at most one ask a day, and
  /// none once today's letter is here.
  bool get _needsLetters =>
      account != null && today == null && _fetchedDay != dayIndexOf(_clock());

  /// [manual]: the refresh button, which always asks. Otherwise (start, timer, background) the server
  /// is asked for letters only when [_needsLetters].
  Future<void> refresh({bool manual = true}) => _guard(() async {
    try {
      await _load(manual: manual);
    } finally {
      await _openDue(); // also offline: letters already here still show on their day
    }
  });

  Future<void> _load({bool manual = true}) async {
    if (account == null) return;
    final api = _api;
    if (!manual && status != null && !_needsLetters) {
      await _openDue();
      return;
    }
    status = await api.status();
    if (status!.linkId != account!.id) {
      // The code was replaced from another device.
      account = account!.withLinkId(status!.linkId);
      await _persist();
    }

    if (manual || _needsLetters) {
      await _syncLetters(api);
      _fetchedDay = dayIndexOf(_clock());
      await _persist();
    }
    await _openDue();
  }

  /// Downloads every letter the server holds that this device lacks, and swaps "opened" with it.
  /// The server keeps letters through the week after they arrive, so one visit a week gets them all.
  Future<void> _syncLetters(ApiClient api) async {
    final remote = await api.letters();
    final local = {for (final l in letters) l.id: l};
    final next = [...letters];
    var changed = false;
    // Forget cleared ids the server no longer holds.
    _cleared.removeWhere((id) => !remote.any((r) => r.id == id));
    for (final r in remote) {
      if (_cleared.contains(r.id)) continue;
      final l = local[r.id];
      if (l == null) {
        next.add(
          Letter(
            id: r.id,
            receivedAt: r.receivedAt,
            openedAt: r.openedAt == null ? null : _shownOn(r.revealDay),
            revealDay: r.revealDay,
            content: await _decrypt(r),
          ),
        );
        changed = true;
      } else if (!l.opened && r.openedAt != null) {
        next[next.indexOf(l)] = l.markOpened(
          _shownOn(r.revealDay),
        ); // opened on another device
        changed = true;
      }
    }
    if (changed) {
      letters = _sorted(next);
      await _persist();
    }
    // Tell the server about letters opened here, so other devices see them as opened.
    final unreported = [
      for (final r in remote)
        if (r.openedAt == null && (local[r.id]?.opened ?? false)) r.id,
    ];
    if (unreported.isNotEmpty) {
      try {
        await api.markOpened(unreported);
      } on ApiException {
        // Not fatal: the next refresh tells it again.
      }
    }
  }

  Future<LetterContent?> _decrypt(RemoteLetter r) async {
    try {
      return await LetterCrypto.decrypt(
        keys: account!.keys,
        epk: r.epk,
        nonce: r.nonce,
        ct: r.ct,
      );
    } on Object {
      return null;
    }
  }

  /// The date a letter counts as shown: its own day, so a letter that came while the app was closed still
  /// appears on the day it was meant for. Today's is stamped with the current time.
  DateTime _shownOn(int revealDay) {
    final now = _clock();
    return revealDay <= 0 || revealDay >= dayIndexOf(now)
        ? now
        : dateOfDay(revealDay);
  }

  /// Shows what is due: the letter of today, and the letters of any earlier days the app was closed for,
  /// each under its own day in "Past letters". One letter per day, in order; later days wait.
  /// Happens by itself whenever the app loads, so nothing to press.
  Future<void> _openDue() async {
    if (account == null) return;
    final today = dayIndexOf(_clock());
    final used = {
      for (final l in letters)
        if (l.openedAt != null) dayIndexOf(l.openedAt!),
    };
    final shown = <int>[];
    var next = [...letters];
    for (final l in waiting) {
      var day = l.revealDay;
      while (used.contains(day)) {
        day++;
      }
      if (day > today) continue;
      used.add(day);
      shown.add(l.id);
      next = [
        for (final x in next)
          x.id == l.id
              ? x.markOpened(day == today ? _clock() : dateOfDay(day))
              : x,
      ];
    }
    if (shown.isEmpty) return;
    letters = _sorted(next);
    await _persist();
    try {
      await _api.markOpened(shown);
    } on Object {
      // The next refresh tells the server.
    }
  }

  /// Adds the letters (and settings) from an exported CSV file. Returns a sentence saying what happened.
  Future<String> importCsv(String csv) async {
    final ImportedFile file;
    try {
      file = parseExportCsv(csv);
    } on FormatException catch (e) {
      return e.message;
    }
    String key(Letter l) =>
        '${l.receivedAt.millisecondsSinceEpoch}|${l.content?.name}|${l.content?.message}';
    final have = {for (final l in letters) key(l): l};
    var nextId = letters.fold<int>(0, (m, l) => l.id < m ? l.id : m) - 1;
    final next = [...letters];
    var added = 0, updated = 0, same = 0;
    for (final l in file.letters) {
      final existing = have[key(l)];
      if (existing == null) {
        final made = Letter(
          id: nextId--,
          receivedAt: l.receivedAt,
          openedAt: l.openedAt,
          content: l.content,
        );
        next.add(made);
        have[key(made)] = made;
        added++;
      } else if (!existing.opened) {
        next[next.indexOf(existing)] = existing.markOpened(
          l.openedAt!,
        ); // opened on the other device
        updated++;
      } else {
        same++;
      }
    }
    var restored = false;
    T? pick<T extends Enum>(List<T> values, String? name) {
      for (final v in values) {
        if (v.name == name) return v;
      }
      return null;
    }

    final s = file.settings;
    final newSettings = settings.copyWith(
      appearance: pick(AppearanceMode.values, s['appearance']),
      accent: pick(AccentPalette.values, s['accent']),
      style: pick(AppStyle.values, s['style']),
      letterFont: pick(LetterFont.values, s['letter_font']),
      letterBg: pick(LetterBg.values, s['letter_background']),
    );
    if (newSettings.siteLook != settings.siteLook ||
        newSettings.style != settings.style) {
      settings = newSettings;
      restored = true;
    }
    letters = _sorted(next);
    await _persist();
    notifyListeners();
    final parts = [
      '$added ${added == 1 ? 'letter' : 'letters'} added',
      if (updated > 0) '$updated marked as opened',
      if (same > 0) '$same already here',
      if (file.skipped > 0) '${file.skipped} skipped',
      if (restored) 'settings restored',
    ];
    return 'Imported: ${parts.join(', ')}.';
  }

  /// Stops (or resumes) accepting letters.
  Future<void> setPaused(bool paused) => _guard(() async {
    status = await _api.setPaused(paused);
  });

  /// Replaces the code and link. The old ones stop working at once; letters are kept.
  Future<void> rotateLink() => _guard(() async {
    final id = await _api.rotateLink();
    account = account!.withLinkId(id);
    await _persist();
    status = await _api.status();
  });

  /// Starts over: deletes every letter (here and on the server) and replaces the code and link.
  /// Deletes every letter from this device only. The mailbox, settings and the server's letters are
  /// untouched, but letters still on the server are not downloaded here again.
  Future<void> clearLettersOnDevice() async {
    _cleared = {
      ..._cleared,
      for (final l in letters)
        if (l.id > 0) l.id,
    };
    letters = const [];
    await _persist();
    notifyListeners();
  }

  Future<void> resetMailbox() => _guard(() async {
    final id = await _api.reset();
    account = account!.withLinkId(id);
    _cleared = {};
    letters = const [];
    await _persist();
    status = await _api.status();
  });

  Future<void> _loadBgImages() async {
    for (final b in settings.customBgs) {
      try {
        final png = await _storage.loadBgImage(b.id);
        if (png != null) await BgImages.put(b.id, png);
      } on Object {
        // A picture that cannot be read is drawn as plain slate.
      }
    }
  }

  /// Adds an uploaded background (a cropped PNG) and uses it for the letters, or for the widget
  /// when [forWidget]. The picture stays on this device; the website never gets it.
  Future<void> addCustomBg(
    String name,
    List<int> png, {
    required bool light,
    bool forWidget = false,
  }) async {
    final id = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    await _storage.saveBgImage(id, png);
    await BgImages.put(id, png);
    final bg = CustomBg(
      id: id,
      name: name.trim().isEmpty ? 'Custom' : name.trim(),
      light: light,
    );
    await updateSettings(
      settings.copyWith(
        customBgs: [...settings.customBgs, bg],
        letterCustom: forWidget ? null : id,
        widgetCustom: forWidget ? id : null,
      ),
    );
  }

  Future<void> renameCustomBg(String id, String name) async {
    final n = name.trim();
    if (n.isEmpty) return;
    await updateSettings(
      settings.copyWith(
        customBgs: [
          for (final b in settings.customBgs)
            b.id == id ? b.copyWith(name: n) : b,
        ],
      ),
    );
  }

  Future<void> deleteCustomBg(String id) async {
    await updateSettings(
      settings.copyWith(
        customBgs: [
          for (final b in settings.customBgs)
            if (b.id != id) b,
        ],
        letterCustom: settings.letterCustom == id ? '' : null,
        widgetCustom: settings.widgetCustom == id ? '' : null,
      ),
    );
    BgImages.drop(id);
    await _storage.deleteBgImage(id);
  }

  Future<void> updateSettings(AppSettings s) async {
    settings = s;
    notifyListeners();
    await _persist();
  }

  /// Set when the server says this mailbox is gone (it was removed for being unused for 6 months, or deleted
  /// by the server owner). Letters already on this device stay here.
  bool mailboxRemoved = false;

  /// After [mailboxRemoved]: leaves the dead mailbox and goes to the first screen to set up a new one. The
  /// letters that were shown are kept (renumbered, like imported ones); the ones not shown yet are lost.
  Future<void> startOver() async {
    var id = -1;
    letters = _sorted([
      for (final l in letters)
        if (l.opened)
          Letter(
            id: id--,
            receivedAt: l.receivedAt,
            openedAt: l.openedAt,
            content: l.content,
          ),
    ]);
    mailboxRemoved = false;
    account = null;
    status = null;
    _sentLook = null;
    await _persist();
    notifyListeners();
  }

  /// Removes this mailbox and its letters from this device. Restoring the backup key later
  /// brings the mailbox back, but not letters that were already opened.
  Future<void> forgetDevice() async {
    _poll?.cancel();
    account = null;
    status = null;
    letters = const [];
    mailboxRemoved = false;
    _sentLook = null;
    await _persist();
    notifyListeners();
  }
}
