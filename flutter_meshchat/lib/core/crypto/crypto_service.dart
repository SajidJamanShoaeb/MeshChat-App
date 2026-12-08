import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';

class EcKeyPairBundle {
  final String publicKeyBase64;
  final String privateKeyJson;

  const EcKeyPairBundle({
    required this.publicKeyBase64,
    required this.privateKeyJson,
  });
}

class EncryptedPayload {
  final String cipherTextBase64;
  final String ivBase64;

  const EncryptedPayload({
    required this.cipherTextBase64,
    required this.ivBase64,
  });
}

class CryptoService {
  static final _random = Random.secure();
  static final _ecdh = Ecdh.p256(lengthBits: 256);
  static final _aesGcm = AesGcm.with256bits();
  static final _pbkdf2 = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: 120000,
    bits: 256,
  );

  static String generateSaltBase64() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    return base64Encode(bytes);
  }

  static Future<String> hashPassword(String password, String saltBase64) async {
    final salt = base64Decode(saltBase64);
    final secretKey = await _pbkdf2.deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: salt,
    );
    final hashBytes = await secretKey.extractBytes();
    return base64Encode(hashBytes);
  }

  static Future<bool> verifyPassword(
    String password,
    String saltBase64,
    String expectedHashBase64,
  ) async {
    final computed = base64Decode(await hashPassword(password, saltBase64));
    final expected = base64Decode(expectedHashBase64);
    if (computed.length != expected.length) return false;
    var diff = 0;
    for (var i = 0; i < computed.length; i++) {
      diff |= computed[i] ^ expected[i];
    }
    return diff == 0;
  }

  static Future<EcKeyPairBundle> generateEcKeyPair() async {
    final keyPair = await _ecdh.newKeyPair();
    final extracted = await keyPair.extract();
    final pubJson = jsonEncode({
      'x': base64Encode(extracted.x),
      'y': base64Encode(extracted.y),
    });
    final privJson = jsonEncode({
      'd': base64Encode(extracted.d),
      'x': base64Encode(extracted.x),
      'y': base64Encode(extracted.y),
    });
    return EcKeyPairBundle(
      publicKeyBase64: base64Encode(utf8.encode(pubJson)),
      privateKeyJson: privJson,
    );
  }

  static Future<String> fingerprintOf(String publicKeyBase64) async {
    if (publicKeyBase64.isEmpty) return 'UNVERIFIED';
    final digest = await Sha256().hash(utf8.encode(publicKeyBase64));
    return digest.bytes
        .take(8)
        .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
        .join(':');
  }

  static Future<EncryptedPayload> encryptForPeer({
    required String plaintext,
    required String senderPrivateKeyJson,
    required String receiverPublicKeyBase64,
  }) async {
    final sharedKey = await _deriveSharedAesKey(
      localPrivateKeyJson: senderPrivateKeyJson,
      remotePublicKeyBase64: receiverPublicKeyBase64,
    );
    final nonce = List<int>.generate(12, (_) => _random.nextInt(256));
    final box = await _aesGcm.encrypt(
      utf8.encode(plaintext),
      secretKey: sharedKey,
      nonce: nonce,
    );
    // Concatenate cipherText + MAC (16 bytes) matching standard AEAD layout
    final combined = Uint8List.fromList([...box.cipherText, ...box.mac.bytes]);
    return EncryptedPayload(
      cipherTextBase64: base64Encode(combined),
      ivBase64: base64Encode(box.nonce),
    );
  }

  static Future<String> decryptFromPeer({
    required String cipherTextBase64,
    required String ivBase64,
    required String receiverPrivateKeyJson,
    required String senderPublicKeyBase64,
  }) async {
    final sharedKey = await _deriveSharedAesKey(
      localPrivateKeyJson: receiverPrivateKeyJson,
      remotePublicKeyBase64: senderPublicKeyBase64,
    );
    final combined = base64Decode(cipherTextBase64);
    if (combined.length < 16) {
      throw const FormatException('Invalid AEAD payload');
    }
    final cipherText = combined.sublist(0, combined.length - 16);
    final macBytes = combined.sublist(combined.length - 16);
    final nonce = base64Decode(ivBase64);

    final clearBytes = await _aesGcm.decrypt(
      SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes)),
      secretKey: sharedKey,
    );
    return utf8.decode(clearBytes);
  }

  static Future<SecretKey> _deriveSharedAesKey({
    required String localPrivateKeyJson,
    required String remotePublicKeyBase64,
  }) async {
    final privMap = jsonDecode(localPrivateKeyJson) as Map<String, dynamic>;
    final pubMap = jsonDecode(utf8.decode(base64Decode(remotePublicKeyBase64)))
        as Map<String, dynamic>;

    final localPair = EcKeyPairData(
      d: base64Decode(privMap['d'] as String),
      x: base64Decode(privMap['x'] as String),
      y: base64Decode(privMap['y'] as String),
      type: KeyPairType.p256,
    );
    final remotePub = EcPublicKey(
      x: base64Decode(pubMap['x'] as String),
      y: base64Decode(pubMap['y'] as String),
      type: KeyPairType.p256,
    );

    final shared = await _ecdh.sharedSecretKey(
      keyPair: localPair,
      remotePublicKey: remotePub,
    );
    final digest = await Sha256().hash(await shared.extractBytes());
    return SecretKey(digest.bytes);
  }
}
