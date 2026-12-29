import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verba_amicorum/core/crypto.dart';

void main() {
  final vector = jsonDecode(File('test/fixtures/vector.json').readAsStringSync()) as Map<String, dynamic>;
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
    final keys = await LetterCrypto.fromPrivateKey(b64Decode(vector['privateKey'] as String));
    expect(b64Encode(keys.publicKey), vector['publicKey']);
  });

  test('a different key cannot decrypt, and tampering is detected', () async {
    final other = await LetterCrypto.generateKeyPair();
    expect(
      LetterCrypto.decrypt(keys: other, epk: letter['epk'], nonce: letter['n'], ct: letter['ct']),
      throwsA(anything),
    );
    final keys = await LetterCrypto.fromPrivateKey(b64Decode(vector['privateKey'] as String));
    final ct = b64Decode(letter['ct'] as String)..[0] ^= 1;
    expect(
      LetterCrypto.decrypt(keys: keys, epk: letter['epk'], nonce: letter['n'], ct: b64Encode(ct)),
      throwsA(anything),
    );
  });
}
