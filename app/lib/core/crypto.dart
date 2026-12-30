import 'dart:convert';

import 'package:cryptography/cryptography.dart';

/// base64url without padding, as used on the wire.
String b64Encode(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('=', '');

List<int> b64Decode(String s) => base64Url.decode(base64Url.normalize(s));

/// An X25519 key pair as raw 32-byte values.
class KeyMaterial {
  const KeyMaterial({required this.privateKey, required this.publicKey});

  final List<int> privateKey;
  final List<int> publicKey;
}

/// A decrypted letter.
class LetterContent {
  const LetterContent({required this.message, required this.name});

  final String message;
  final String name;
}

/// Letter decryption (docs/PROTOCOL.md): ephemeral X25519 -> HKDF-SHA256 ->
/// AES-256-GCM. The private key never leaves this device.
class LetterCrypto {
  LetterCrypto._();

  static const maxMessage = 150;
  static const maxName = 15;
  static const plaintextBytes = 1024;

  static final _x25519 = X25519();
  static final _gcm = AesGcm.with256bits();
  static final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  static const _info = 'verba-v1';
  static const _macLength = 16;

  static Future<KeyMaterial> generateKeyPair() async {
    final pair = await _x25519.newKeyPair();
    return _material(await pair.extract());
  }

  /// Rebuilds the public key from a stored private key.
  static Future<KeyMaterial> fromPrivateKey(List<int> privateKey) async {
    final pair = await _x25519.newKeyPairFromSeed(privateKey);
    return _material(await pair.extract());
  }

  static Future<KeyMaterial> _material(SimpleKeyPairData data) async {
    return KeyMaterial(
      privateKey: await data.extractPrivateKeyBytes(),
      publicKey: (await data.extractPublicKey()).bytes,
    );
  }

  /// Writes a letter for the owner of [recipientPublicKey] (what the sending website does).
  /// Returns the wire format `{v, epk, n, ct}` from docs/PROTOCOL.md. Letters are padded to a
  /// fixed size so the server learns nothing about their length.
  static Future<Map<String, Object>> encrypt({
    required List<int> recipientPublicKey,
    required String message,
    String name = '',
  }) async {
    final eph = await _x25519.newKeyPair();
    final epk = (await eph.extractPublicKey()).bytes;
    final shared = await _x25519.sharedSecretKey(
      keyPair: eph,
      remotePublicKey: SimplePublicKey(
        recipientPublicKey,
        type: KeyPairType.x25519,
      ),
    );
    final key = await _hkdf.deriveKey(
      secretKey: shared,
      nonce: [...epk, ...recipientPublicKey], // HKDF salt
      info: utf8.encode(_info),
    );
    final plain = utf8.encode(
      jsonEncode({
        'm': _clean(message, maxMessage),
        'n': _clean(name, maxName),
      }),
    );
    if (plain.length > plaintextBytes) {
      throw const FormatException('letter too long');
    }
    final padded = List<int>.filled(plaintextBytes, 0x20)
      ..setRange(0, plain.length, plain); // spaces; JSON ignores them
    final box = await _gcm.encrypt(padded, secretKey: key);
    return {
      'v': 1,
      'epk': b64Encode(epk),
      'n': b64Encode(box.nonce),
      'ct': b64Encode([...box.cipherText, ...box.mac.bytes]),
    };
  }

  /// Control characters become spaces; cut to [max] characters (emoji count as one).
  static String _clean(String s, int max) => String.fromCharCodes(
    s.replaceAll(RegExp(r'[\u0000-\u001f\u007f]'), ' ').trim().runes.take(max),
  );

  /// Throws if the letter was not made for [keys] or was tampered with.
  static Future<LetterContent> decrypt({
    required KeyMaterial keys,
    required String epk,
    required String nonce,
    required String ct,
  }) async {
    final epkBytes = b64Decode(epk);
    final pair = SimpleKeyPairData(
      keys.privateKey,
      publicKey: SimplePublicKey(keys.publicKey, type: KeyPairType.x25519),
      type: KeyPairType.x25519,
    );
    final shared = await _x25519.sharedSecretKey(
      keyPair: pair,
      remotePublicKey: SimplePublicKey(epkBytes, type: KeyPairType.x25519),
    );
    final key = await _hkdf.deriveKey(
      secretKey: shared,
      nonce: [...epkBytes, ...keys.publicKey], // HKDF salt
      info: utf8.encode(_info),
    );
    final raw = b64Decode(ct);
    final box = SecretBox(
      raw.sublist(0, raw.length - _macLength),
      nonce: b64Decode(nonce),
      mac: Mac(raw.sublist(raw.length - _macLength)),
    );
    final plain = await _gcm.decrypt(box, secretKey: key);
    final json = jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
    return LetterContent(
      message: json['m'] as String? ?? '',
      name: json['n'] as String? ?? '',
    );
  }
}
