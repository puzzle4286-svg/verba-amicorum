import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:verba_amicorum/core/updater.dart';

Future<String> sha(List<int> b) async => (await Sha256().hash(
  b,
)).bytes.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

void main() {
  test('version comparison', () {
    expect(Updater.isNewer('v0.3.0', '0.2.0'), isTrue);
    expect(Updater.isNewer('1.10.0', '1.9.9'), isTrue);
    expect(Updater.isNewer('0.2.0', '0.2.0'), isFalse);
    expect(Updater.isNewer('0.1.9', '0.2.0'), isFalse);
    expect(Updater.isNewer('0.2.1-beta', '0.2.0'), isTrue);
  });

  String release(
    String tag, {
    bool assets = true,
    String host = 'github.com',
  }) => jsonEncode({
    'tag_name': tag,
    'assets': assets
        ? [
            {
              'name': 'verba-amicorum-linux-x64.tar.gz',
              'browser_download_url':
                  'https://$host/r/verba-amicorum-linux-x64.tar.gz',
            },
            {
              'name': 'verba-amicorum-linux-x64.tar.gz.sha256',
              'browser_download_url':
                  'https://$host/r/verba-amicorum-linux-x64.tar.gz.sha256',
            },
          ]
        : [],
  });

  Updater updater(http.Client c, Directory install) =>
      Updater(client: c, installDir: install);

  Future<Directory> fakeInstall(Directory root, String version) async {
    final d = Directory('${root.path}/verba-amicorum')..createSync();
    File('${d.path}/verba-amicorum').writeAsStringSync('old binary $version');
    File('${d.path}/.verba-amicorum-install').writeAsStringSync(version);
    Directory('${d.path}/data/flutter_assets').createSync(recursive: true);
    return d;
  }

  test('android: finds the APK and only offers it to download', () async {
    final json = jsonEncode({
      'tag_name': 'v0.6.0',
      'assets': [
        {
          'name': 'verba-amicorum-android.apk',
          'browser_download_url':
              'https://github.com/r/verba-amicorum-android.apk',
        },
      ],
    });
    final u = Updater(
      client: MockClient((_) async => http.Response(json, 200)),
      android: true,
    );
    expect(u.canCheck, isTrue);
    expect(u.canSelfUpdate, isFalse);
    final info = (await u.check('0.5.6'))!;
    expect(info.version, '0.6.0');
    expect(
      info.apkUrl.toString(),
      'https://github.com/r/verba-amicorum-android.apk',
    );
    expect(info.tarUrl, isNull);
    expect(await u.check('0.6.0'), isNull);
    // A release without the APK offers nothing.
    final none = Updater(
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({'tag_name': 'v0.7.0', 'assets': []}),
          200,
        ),
      ),
      android: true,
    );
    expect(await none.check('0.6.0'), isNull);
  });

  test(
    'check: finds a newer release, ignores same, missing, and untrusted hosts',
    () async {
      final root = await Directory.systemTemp.createTemp('verba-amicorum-upd');
      addTearDown(() => root.delete(recursive: true));
      final dir = await fakeInstall(root, '0.2.0');

      http.Client answer(int code, String body) =>
          MockClient((_) async => http.Response(body, code));

      expect(
        (await updater(
          answer(200, release('v0.3.0')),
          dir,
        ).check('0.2.0'))!.version,
        '0.3.0',
      );
      expect(
        await updater(answer(200, release('v0.2.0')), dir).check('0.2.0'),
        isNull,
      );
      expect(await updater(answer(404, '{}'), dir).check('0.2.0'), isNull);
      expect(
        await updater(
          answer(200, release('v0.3.0', assets: false)),
          dir,
        ).check('0.2.0'),
        isNull,
      );
      expect(
        await updater(
          answer(200, release('v0.3.0', host: 'evil.example')),
          dir,
        ).check('0.2.0'),
        isNull,
      );
      await expectLater(
        updater(answer(500, ''), dir).check('0.2.0'),
        throwsA(isA<UpdateException>()),
      );
    },
  );

  test('only an installed copy (with the marker) can update itself', () async {
    final root = await Directory.systemTemp.createTemp('verba-amicorum-upd');
    addTearDown(() => root.delete(recursive: true));
    final dir = await fakeInstall(root, '0.2.0');
    expect(
      updater(
        MockClient((_) async => http.Response('', 500)),
        dir,
      ).canSelfUpdate,
      isTrue,
    );
    File('${dir.path}/.verba-amicorum-install').deleteSync();
    expect(
      updater(
        MockClient((_) async => http.Response('', 500)),
        dir,
      ).canSelfUpdate,
      isFalse,
    );
  });

  Future<List<int>> buildTar(Directory root, String version) async {
    final src = Directory('${root.path}/src/verba-amicorum')
      ..createSync(recursive: true);
    File('${src.path}/verba-amicorum').writeAsStringSync('new binary $version');
    Directory('${src.path}/data/flutter_assets').createSync(recursive: true);
    File('${src.path}/data/flutter_assets/a').writeAsStringSync('asset');
    final out = '${root.path}/pkg.tar.gz';
    final r = await Process.run('tar', [
      '-czf',
      out,
      '-C',
      '${root.path}/src',
      'verba-amicorum',
    ]);
    expect(r.exitCode, 0);
    return File(out).readAsBytesSync();
  }

  test(
    'install: verifies, swaps the program, keeps data outside the install folder',
    () async {
      final root = await Directory.systemTemp.createTemp('verba-amicorum-upd');
      addTearDown(() => root.delete(recursive: true));
      final dir = await fakeInstall(root, '0.2.0');
      final data = File('${root.path}/user-data.json')
        ..writeAsStringSync('my letters'); // lives elsewhere
      final tar = await buildTar(root, '0.3.0');
      final client = MockClient.streaming((req, _) async {
        final bytes = req.url.path.endsWith('.sha256')
            ? utf8.encode(
                '${await sha(tar)}  verba-amicorum-linux-x64.tar.gz\n',
              )
            : tar;
        return http.StreamedResponse(Stream.value(bytes), 200);
      });
      final u = updater(client, dir);
      final info = (await updater(
        MockClient((_) async => http.Response(release('v0.3.0'), 200)),
        dir,
      ).check('0.2.0'))!;

      final exe = await u.install(info);

      expect(exe, '${dir.path}/verba-amicorum');
      expect(File(exe).readAsStringSync(), 'new binary 0.3.0');
      expect(
        File('${dir.path}/.verba-amicorum-install').readAsStringSync(),
        '0.3.0',
      );
      expect(
        File('${dir.path}.old/verba-amicorum').readAsStringSync(),
        'old binary 0.2.0',
      );
      expect(data.readAsStringSync(), 'my letters');
      expect(Directory('${dir.path}.update').existsSync(), isFalse);

      await u.cleanUp();
      expect(Directory('${dir.path}.old').existsSync(), isFalse);
    },
  );

  test('install: a wrong checksum changes nothing', () async {
    final root = await Directory.systemTemp.createTemp('verba-amicorum-upd');
    addTearDown(() => root.delete(recursive: true));
    final dir = await fakeInstall(root, '0.2.0');
    final tar = await buildTar(root, '0.3.0');
    final client = MockClient.streaming((req, _) async {
      final bytes = req.url.path.endsWith('.sha256')
          ? utf8.encode('${'0' * 64}  x')
          : tar;
      return http.StreamedResponse(Stream.value(bytes), 200);
    });
    final info = (await updater(
      MockClient((_) async => http.Response(release('v0.3.0'), 200)),
      dir,
    ).check('0.2.0'))!;

    await expectLater(
      updater(client, dir).install(info),
      throwsA(isA<UpdateException>()),
    );
    expect(
      File('${dir.path}/verba-amicorum').readAsStringSync(),
      'old binary 0.2.0',
    );
    expect(Directory('${dir.path}.old').existsSync(), isFalse);
  });

  test(
    'install: refuses a tarball that is not a Verba Amicorum build',
    () async {
      final root = await Directory.systemTemp.createTemp('verba-amicorum-upd');
      addTearDown(() => root.delete(recursive: true));
      final dir = await fakeInstall(root, '0.2.0');
      final junk = Directory('${root.path}/src/other')
        ..createSync(recursive: true);
      File('${junk.path}/readme').writeAsStringSync('hi');
      await Process.run('tar', [
        '-czf',
        '${root.path}/j.tar.gz',
        '-C',
        '${root.path}/src',
        'other',
      ]);
      final tar = File('${root.path}/j.tar.gz').readAsBytesSync();
      final client = MockClient.streaming((req, _) async {
        final bytes = req.url.path.endsWith('.sha256')
            ? utf8.encode(await sha(tar))
            : tar;
        return http.StreamedResponse(Stream.value(bytes), 200);
      });
      final info = (await updater(
        MockClient((_) async => http.Response(release('v0.3.0'), 200)),
        dir,
      ).check('0.2.0'))!;
      await expectLater(
        updater(client, dir).install(info),
        throwsA(isA<UpdateException>()),
      );
      expect(
        File('${dir.path}/verba-amicorum').readAsStringSync(),
        'old binary 0.2.0',
      );
    },
  );
}
