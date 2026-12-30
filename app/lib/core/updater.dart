import 'dart:convert' show jsonDecode;
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;

import 'profile.dart';

const releaseRepo = 'puzzle4286-svg/verba-amicorum';
const _assetName = 'verba-amicorum-linux-x64.tar.gz';
const apkAssetName = 'verba-amicorum-android.apk';
const _maxBytes = 200 * 1024 * 1024;

class UpdateInfo {
  const UpdateInfo({
    required this.version,
    this.tarUrl,
    this.sumUrl,
    this.apkUrl,
  });

  final String version;

  /// Linux: the release tarball and its checksum, installed in place by the app.
  final Uri? tarUrl;
  final Uri? sumUrl;

  /// Android: the APK. The app only opens it in the browser; the person installs it themselves.
  final Uri? apkUrl;
}

class UpdateException implements Exception {
  UpdateException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Updates an installed copy of the app from GitHub Releases, in place.
///
/// Your data (letters, key, settings) lives in the app's data folder, not in the install
/// folder, so replacing the program never touches it.
class Updater {
  Updater({
    http.Client? client,
    this.repo = releaseRepo,
    Directory? installDir,
    bool? android,
  }) : _http = client ?? http.Client(),
       android = android ?? Platform.isAndroid,
       installDir = installDir ?? File(Platform.resolvedExecutable).parent;

  /// On Android the app only says a new version exists and where to get it.
  final bool android;

  /// Whether it makes sense to ask GitHub for a newer version.
  bool get canCheck => canSelfUpdate || android;

  final http.Client _http;
  final String repo;
  final Directory installDir;

  /// Only a copy put there by the install script (it leaves a marker file) updates itself:
  /// never a `flutter run` build, a source checkout, or the Dev app.
  bool get canSelfUpdate =>
      Platform.isLinux &&
      !isDevProfile &&
      File('${installDir.path}/.verba-amicorum-install').existsSync();

  /// "1.10.0" > "1.9.2". Ignores a leading v and anything after a dash or plus.
  static bool isNewer(String candidate, String current) {
    List<int> parts(String v) => v
        .replaceFirst(RegExp('^[vV]'), '')
        .split(RegExp('[-+]'))
        .first
        .split('.')
        .map((p) => int.tryParse(p) ?? 0)
        .toList();
    final a = parts(candidate), b = parts(current);
    for (var i = 0; i < 3; i++) {
      final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
      if (x != y) return x > y;
    }
    return false;
  }

  static bool _trusted(Uri u) =>
      u.scheme == 'https' &&
      (u.host == 'github.com' || u.host.endsWith('.githubusercontent.com'));

  /// The newest release if it is newer than [current] and has the files we need; else null.
  Future<UpdateInfo?> check(String current) async {
    final res = await _http
        .get(
          Uri.https('api.github.com', '/repos/$repo/releases/latest'),
          headers: {
            'accept': 'application/vnd.github+json',
            'user-agent': 'verba-amicorum-updater',
          },
        )
        .timeout(const Duration(seconds: 15));
    if (res.statusCode == 404) return null; // no release yet
    if (res.statusCode != 200) {
      throw UpdateException('GitHub answered ${res.statusCode}.');
    }
    final j = _json(res.body);
    final tag = j['tag_name'];
    if (tag is! String || !isNewer(tag, current)) return null;
    Uri? find(String name) {
      for (final a in (j['assets'] as List<dynamic>? ?? const [])) {
        if (a is Map &&
            a['name'] == name &&
            a['browser_download_url'] is String) {
          final u = Uri.parse(a['browser_download_url'] as String);
          return _trusted(u) ? u : null;
        }
      }
      return null;
    }

    final version = tag.replaceFirst(RegExp('^[vV]'), '');
    if (android) {
      final apk = find(apkAssetName);
      return apk == null ? null : UpdateInfo(version: version, apkUrl: apk);
    }
    final tar = find(_assetName), sum = find('$_assetName.sha256');
    if (tar == null || sum == null) return null;
    return UpdateInfo(version: version, tarUrl: tar, sumUrl: sum);
  }

  static Map<String, dynamic> _json(String body) {
    try {
      return jsonDecode(body) as Map<String, dynamic>;
    } on Object {
      throw UpdateException('Unexpected answer from GitHub.');
    }
  }

  /// Downloads, checks and swaps in the new version. Returns the path of the new program.
  /// The caller then starts it and exits.
  Future<String> install(UpdateInfo info) async {
    if (!canSelfUpdate) {
      throw UpdateException(
        'This copy was not installed with the install script.',
      );
    }
    final tarUrl = info.tarUrl, sumUrl = info.sumUrl;
    if (tarUrl == null || sumUrl == null) {
      throw UpdateException('There is nothing to install for this system.');
    }
    final dir = installDir.path;
    final work = Directory('$dir.update');
    if (await work.exists()) await work.delete(recursive: true);
    await work.create();
    try {
      final tarBytes = await _download(tarUrl);
      final want = RegExp(
        r'[0-9a-fA-F]{64}',
      ).firstMatch(String.fromCharCodes(await _download(sumUrl)))?.group(0);
      final got = _hex((await Sha256().hash(tarBytes)).bytes);
      if (want == null || want.toLowerCase() != got) {
        throw UpdateException(
          'The download did not match its checksum, so it was not installed.',
        );
      }
      final tarFile = File('${work.path}/$_assetName')
        ..writeAsBytesSync(tarBytes);
      final out = Directory('${work.path}/new')..createSync();
      final r = await Process.run('tar', [
        '-xzf',
        tarFile.path,
        '-C',
        out.path,
        '--strip-components=1',
        '--no-same-owner',
      ]);
      if (r.exitCode != 0) {
        throw UpdateException('Could not unpack the update.');
      }
      if (!File('${out.path}/verba-amicorum').existsSync() ||
          !Directory('${out.path}/data/flutter_assets').existsSync()) {
        throw UpdateException('The update is not a Verba Amicorum build.');
      }
      File(
        '${out.path}/.verba-amicorum-install',
      ).writeAsStringSync(info.version);
      await Process.run('chmod', ['755', '${out.path}/verba-amicorum']);

      // Swap by renaming: the running program keeps its old files until it exits.
      final old = Directory('$dir.old');
      if (await old.exists()) await old.delete(recursive: true);
      await installDir.rename(old.path);
      try {
        await out.rename(dir);
      } on Object {
        await old.rename(dir); // put the old version back
        rethrow;
      }
      return '$dir/verba-amicorum';
    } finally {
      if (await work.exists()) await work.delete(recursive: true);
    }
  }

  /// Removes the previous version left behind by the last update.
  Future<void> cleanUp() async {
    final old = Directory('${installDir.path}.old');
    if (await old.exists()) await old.delete(recursive: true);
  }

  Future<List<int>> _download(Uri url) async {
    final req = http.Request('GET', url)
      ..headers['user-agent'] = 'verba-amicorum-updater';
    final res = await _http.send(req).timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) {
      throw UpdateException('Download failed (${res.statusCode}).');
    }
    final bytes = <int>[];
    await for (final chunk in res.stream) {
      bytes.addAll(chunk);
      if (bytes.length > _maxBytes) {
        throw UpdateException('The download is too large.');
      }
    }
    return bytes;
  }

  static String _hex(List<int> b) =>
      b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
}
