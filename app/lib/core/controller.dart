import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'api.dart';
import 'crypto.dart';
import 'storage.dart';

/// An opened letter, decrypted on this device.
class Letter {
  const Letter({
    required this.id,
    required this.openedAt,
    required this.receivedAt,
    this.content,
  });

  final int id;
  final DateTime openedAt;
  final DateTime receivedAt;

  /// Null when the letter could not be decrypted.
  final LetterContent? content;
}

/// App state: the account, what the server says, and decrypted letters.
class AppController extends ChangeNotifier {
  AppController(this._storage, {this._httpClient, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final Storage _storage;
  final http.Client? _httpClient;
  final DateTime Function() _clock;

  Account? account;
  AppSettings settings = const AppSettings();
  MailboxStatus? status;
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
    notifyListeners();
    if (account != null) {
      await refresh();
      _poll = Timer.periodic(const Duration(minutes: 5), (_) => refresh());
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  void clearError() => error = null;

  /// The letter opened today, if any.
  Letter? get today {
    if (letters.isEmpty) return null;
    final now = _clock();
    final l = letters.first;
    final d = l.openedAt;
    return d.year == now.year && d.month == now.month && d.day == now.day ? l : null;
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

  /// Creates a new mailbox on [serverInput] with a fresh key pair.
  Future<void> createMailbox(String serverInput, {String inviteCode = ''}) => _guard(() async {
    final server = normalizeServerUrl(serverInput);
    if (server == null) {
      error = 'Enter a server address like https://postbox.example.workers.dev';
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

  /// Restores a mailbox from a backup code.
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
    await _storage.save(StoredData(account: a, settings: settings));
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(minutes: 5), (_) => refresh());
    await _load();
  }

  Future<void> refresh() => _guard(_load);

  Future<void> _load() async {
    if (account == null) return;
    final api = _api;
    status = await api.status();
    if (status!.linkId != account!.id) {
      // The link was replaced from another device.
      account = account!.withLinkId(status!.linkId);
      await _storage.save(StoredData(account: account, settings: settings));
    }
    final remote = await api.openedLetters();
    letters = [for (final r in remote) await _decrypt(r)];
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

  /// Replaces the public link. The old one stops working at once.
  Future<void> rotateLink() => _guard(() async {
    final id = await _api.rotateLink();
    account = account!.withLinkId(id);
    await _storage.save(StoredData(account: account, settings: settings));
    status = await _api.status();
  });

  Future<void> updateSettings(AppSettings s) async {
    settings = s;
    notifyListeners();
    await _storage.save(StoredData(account: account, settings: s));
  }

  /// Removes this mailbox from this device. Letters stay on the server,
  /// encrypted, and can be read again with the backup key.
  Future<void> forgetDevice() async {
    _poll?.cancel();
    account = null;
    status = null;
    letters = const [];
    await _storage.save(StoredData(settings: settings));
    notifyListeners();
  }
}
