import 'dart:async';
import 'dart:io' show Process, ProcessStartMode, exit;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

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
  AppSettings settings = const AppSettings();
  MailboxStatus? status;

  /// Opened letters, newest first. Stored on this device only.
  List<Letter> letters = const [];
  bool busy = false;

  /// Last problem worth showing; the UI shows it once and calls [clearError].
  String? error;

  Timer? _poll;

  ApiClient get _api => ApiClient(account!.serverUrl, token: account!.token, client: _httpClient);

  Future<void> init() async {
    final data = await _storage.load();
    account = data.account;
    settings = data.settings;
    _sentLook = data.sentLook;
    letters = [...data.letters]..sort((a, b) => b.openedAt.compareTo(a.openedAt));
    notifyListeners();
    final u = updater;
    if (u != null && u.canSelfUpdate) {
      unawaited(u.cleanUp());
      unawaited(checkForUpdate(silent: true));
    }
    if (account != null) {
      await refresh();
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
        bg: settings.letterBg.name,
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
    if (u == null || !u.canSelfUpdate) return;
    try {
      update = await u.check(appVersion);
      if (update == null && !silent) error = 'You have the latest version ($appVersion).';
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
      final f = await writeExport(buildExportCsv(letters: letters, settings: settings, now: now), now: now);
      return f.path;
    } on Object catch (e) {
      error = 'Could not export: $e';
      notifyListeners();
      return null;
    }
  }

  void _startPolling() {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(minutes: 5), (_) => refresh());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  void clearError() => error = null;

  Future<void> _persist() =>
      _storage.save(StoredData(account: account, settings: settings, letters: letters, sentLook: _sentLook));

  /// The letter opened today, if any.
  Letter? get today {
    if (letters.isEmpty) return null;
    final now = _clock();
    final d = letters.first.openedAt;
    return d.year == now.year && d.month == now.month && d.day == now.day ? letters.first : null;
  }

  Future<void> _guard(Future<void> Function() body) async {
    if (busy) return;
    busy = true;
    notifyListeners();
    try {
      await body();
    } on ApiException catch (e) {
      error = e.message;
    } on Object catch (e) {
      error = 'Could not complete that: $e';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Creates your mailbox on [serverInput] with a fresh key pair and a one-time [inviteCode].
  Future<void> createMailbox(String serverInput, {required String inviteCode}) => _guard(() async {
    final server = normalizeServerUrl(serverInput);
    if (server == null) {
      error = 'Enter a server address like https://verba-amicorum.example.workers.dev';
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
    await _adopt(Account(serverUrl: server, id: reg.id, token: reg.token, keys: keys));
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
    letters = const [];
    await _persist();
    _startPolling();
    await _load();
  }

  Future<void> refresh() => _guard(_load);

  Future<void> _load() async {
    if (account == null) return;
    final api = _api;
    status = await api.status();
    if (status!.linkId != account!.id) {
      // The code was replaced from another device.
      account = account!.withLinkId(status!.linkId);
      await _persist();
    }

    // Anything the server still holds as "opened" is saved here first, then confirmed.
    final remote = await api.openedLetters();
    if (remote.isEmpty) return;
    final known = {for (final l in letters) l.id};
    final added = [
      for (final r in remote)
        if (!known.contains(r.id)) await _decrypt(r),
    ];
    if (added.isNotEmpty) {
      letters = [...letters, ...added]..sort((a, b) => b.openedAt.compareTo(a.openedAt));
      await _persist();
    }
    try {
      await api.ack([for (final r in remote) r.id]); // the server deletes its copies
    } on ApiException {
      // Not fatal: the next refresh confirms them again.
    }
  }

  Future<Letter> _decrypt(RemoteLetter r) async {
    LetterContent? content;
    try {
      content = await LetterCrypto.decrypt(keys: account!.keys, epk: r.epk, nonce: r.nonce, ct: r.ct);
    } on Object {
      content = null;
    }
    return Letter(id: r.id, openedAt: r.openedAt, receivedAt: r.receivedAt, content: content);
  }

  /// Opens the next waiting letter (one per day).
  Future<void> openToday() => _guard(() async {
    try {
      await _api.openNext();
    } on ApiException catch (e) {
      // Out of step with the server (e.g. opened on another device): resync.
      if (e.code != 'already_opened_today' && e.code != 'nothing_waiting') rethrow;
      error = e.message;
    }
    await _load();
  });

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
  Future<void> resetMailbox() => _guard(() async {
    final id = await _api.reset();
    account = account!.withLinkId(id);
    letters = const [];
    await _persist();
    status = await _api.status();
  });

  Future<void> updateSettings(AppSettings s) async {
    settings = s;
    notifyListeners();
    await _persist();
  }

  /// Removes this mailbox and its letters from this device. Restoring the backup key later
  /// brings the mailbox back, but not letters that were already opened.
  Future<void> forgetDevice() async {
    _poll?.cancel();
    account = null;
    status = null;
    letters = const [];
    _sentLook = null;
    await _persist();
    notifyListeners();
  }
}
