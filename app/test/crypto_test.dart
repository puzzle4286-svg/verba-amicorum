import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verba_amicorum/core/crypto.dart';

void main() {
  final vector =
      jsonDecode(File('test/fixtures/vector.json').readAsStringSync())
          as Map<String, dynamic>;
  final letter = vector['letter'] as Map<String, dynamic>;

  test('decrypts a letter produced by the website code', () async {
    final keys = KeyMaterial(
      privateKey: b64Decode(vector['privateKey'] as String),
      publicKey: b64Decode(vector['publicKey'] as String),
    );
    final out = await LetterCrypto.decrypt(
      keys: keys,
      epk: letter['epk'] as String,
      nonce: letter['n'] as String,
      ct: letter['ct'] as String,
    );
    expect(out.message, vector['message']);
    expect(out.name, vector['name']);
  });

  test('public key can be rebuilt from the private key', () async {
    final keys = await LetterCrypto.fromPrivateKey(
      b64Decode(vector['privateKey'] as String),
    );
    expect(b64Encode(keys.publicKey), vector['publicKey']);
  });

  test('a different key cannot decrypt, and tampering is detected', () async {
    final other = await LetterCrypto.generateKeyPair();
    expect(
      LetterCrypto.decrypt(
        keys: other,
        epk: letter['epk'],
        nonce: letter['n'],
        ct: letter['ct'],
      ),
      throwsA(anything),
    );
    final keys = await LetterCrypto.fromPrivateKey(
      b64Decode(vector['privateKey'] as String),
    );
    final ct = b64Decode(letter['ct'] as String)..[0] ^= 1;
    expect(
      LetterCrypto.decrypt(
        keys: keys,
        epk: letter['epk'],
        nonce: letter['n'],
        ct: b64Encode(ct),
      ),
      throwsA(anything),
    );
  });

  group('writing letters (what the sending website does)', () {
    test(
      'the owner can read what was written, and the size never changes',
      () async {
        final keys = await LetterCrypto.generateKeyPair();
        final short = await LetterCrypto.encrypt(
          recipientPublicKey: keys.publicKey,
          message: 'Hi',
          name: 'Jo',
        );
        final long = await LetterCrypto.encrypt(
          recipientPublicKey: keys.publicKey,
          message: '😀' * 150,
          name: 'Zoë' * 5,
        );
        for (final l in [short, long]) {
          expect((l['ct'] as String).length, 1387);
          expect((l['epk'] as String).length, 43);
          expect((l['n'] as String).length, 16);
          expect(l['v'], 1);
        }
        final out = await LetterCrypto.decrypt(
          keys: keys,
          epk: short['epk'] as String,
          nonce: short['n'] as String,
          ct: short['ct'] as String,
        );
        expect((out.message, out.name), ('Hi', 'Jo'));
        final big = await LetterCrypto.decrypt(
          keys: keys,
          epk: long['epk'] as String,
          nonce: long['n'] as String,
          ct: long['ct'] as String,
        );
        expect(big.message, '😀' * 150);
      },
    );

    test(
      'cuts to the limits and turns control characters into spaces',
      () async {
        final keys = await LetterCrypto.generateKeyPair();
        final l = await LetterCrypto.encrypt(
          recipientPublicKey: keys.publicKey,
          message: 'a' * 200,
          name: 'x\ny${'z' * 30}',
        );
        final out = await LetterCrypto.decrypt(
          keys: keys,
          epk: l['epk'] as String,
          nonce: l['n'] as String,
          ct: l['ct'] as String,
        );
        expect(out.message, 'a' * 150);
        expect(out.name, 'x y${'z' * 12}');
      },
    );

    test('a stranger cannot read it', () async {
      final keys = await LetterCrypto.generateKeyPair();
      final other = await LetterCrypto.generateKeyPair();
      final l = await LetterCrypto.encrypt(
        recipientPublicKey: keys.publicKey,
        message: 'secret',
      );
      expect(
        LetterCrypto.decrypt(
          keys: other,
          epk: l['epk'] as String,
          nonce: l['n'] as String,
          ct: l['ct'] as String,
        ),
        throwsA(anything),
      );
    });

    test('writes a letter for the server tests to decrypt', () async {
      if (Platform.environment['WRITE_VECTOR'] != '1') return;
      final keys = await LetterCrypto.generateKeyPair();
      final l = await LetterCrypto.encrypt(
        recipientPublicKey: keys.publicKey,
        message: 'Hello from Dart ✉️',
        name: 'Zoë',
      );
      File('../server/test/fixtures/dart-letter.json').writeAsStringSync(
        '${const JsonEncoder.withIndent('  ').convert({'privateKey': b64Encode(keys.privateKey), 'publicKey': b64Encode(keys.publicKey), 'message': 'Hello from Dart ✉️', 'name': 'Zoë', 'letter': l})}\n',
      );
    });
  });
}
