import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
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

// Top-level Isolate workers using pure-Dart X25519 + PBKDF2-HMAC-SHA256 + AES-256-GCM
// (Works natively across Android, Linux, Windows, macOS, and iOS without UnimplementedError).
Future<String> _isolateHashPassword((String password, String saltBase64) args) async {
  final (password, saltBase64) = args;
  final pbkdf2 = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: 15000,
    bits: 256,
  );
  final salt = base64Decode(saltBase64);
  final secretKey = await pbkdf2.deriveKey(
    secretKey: SecretKey(utf8.encode(password)),
    nonce: salt,
  );
  final hashBytes = await secretKey.extractBytes();
  return base64Encode(hashBytes);
}

Future<EcKeyPairBundle> _isolateGenerateX25519KeyPair(Object? _) async {
  final x25519 = X25519();
  final keyPair = await x25519.newKeyPair();
  final SimplePublicKey publicKey = await keyPair.extractPublicKey();
  final List<int> privateBytes = await keyPair.extractPrivateKeyBytes();

  final pubBase64 = base64Encode(publicKey.bytes);
  final privJson = jsonEncode({
    'kty': 'x25519',
    'd': base64Encode(privateBytes),
    'p': pubBase64,
  });
  return EcKeyPairBundle(
    publicKeyBase64: pubBase64,
    privateKeyJson: privJson,
  );
}

Future<EcKeyPairBundle> _isolateGenerateEd25519KeyPair(Object? _) async {
  final ed = Ed25519();
  final keyPair = await ed.newKeyPair();
  final SimplePublicKey publicKey = await keyPair.extractPublicKey();
  final List<int> privateBytes = await keyPair.extractPrivateKeyBytes();

  final pubBase64 = base64Encode(publicKey.bytes);
  final privJson = jsonEncode({
    'kty': 'ed25519',
    'd': base64Encode(privateBytes),
    'p': pubBase64,
  });
  return EcKeyPairBundle(
    publicKeyBase64: pubBase64,
    privateKeyJson: privJson,
  );
}

Future<EncryptedPayload> _isolateEncryptForPeer(
  (String plaintext, String senderPrivateKeyJson, String receiverPublicKeyBase64) args,
) async {
  final (plaintext, senderPrivJson, receiverPubBase64) = args;
  final sharedKey = await _deriveSharedAesKeyInWorker(
    localPrivateKeyJson: senderPrivJson,
    remotePublicKeyBase64: receiverPubBase64,
  );
  final random = Random.secure();
  final nonce = List<int>.generate(12, (_) => random.nextInt(256));
  final aesGcm = AesGcm.with256bits();
  final box = await aesGcm.encrypt(
    utf8.encode(plaintext),
    secretKey: sharedKey,
    nonce: nonce,
  );
  final combined = Uint8List.fromList([...box.cipherText, ...box.mac.bytes]);
  return EncryptedPayload(
    cipherTextBase64: base64Encode(combined),
    ivBase64: base64Encode(box.nonce),
  );
}

Future<String> _isolateDecryptFromPeer(
  (String cipherTextBase64, String ivBase64, String receiverPrivJson, String senderPubBase64) args,
) async {
  final (cipherTextBase64, ivBase64, receiverPrivJson, senderPubBase64) = args;
  final sharedKey = await _deriveSharedAesKeyInWorker(
    localPrivateKeyJson: receiverPrivJson,
    remotePublicKeyBase64: senderPubBase64,
  );
  final combined = base64Decode(cipherTextBase64);
  if (combined.length < 16) {
    throw const FormatException('Invalid AEAD payload');
  }
  final cipherText = combined.sublist(0, combined.length - 16);
  final macBytes = combined.sublist(combined.length - 16);
  final nonce = base64Decode(ivBase64);
  final aesGcm = AesGcm.with256bits();
  final clearBytes = await aesGcm.decrypt(
    SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes)),
    secretKey: sharedKey,
  );
  return utf8.decode(clearBytes);
}

Future<EncryptedPayload> _isolateEncryptBytesForPeer(
  (Uint8List rawBytes, String senderPrivateKeyJson, String receiverPublicKeyBase64) args,
) async {
  final (rawBytes, senderPrivJson, receiverPubBase64) = args;
  final sharedKey = await _deriveSharedAesKeyInWorker(
    localPrivateKeyJson: senderPrivJson,
    remotePublicKeyBase64: receiverPubBase64,
  );
  final random = Random.secure();
  final nonce = List<int>.generate(12, (_) => random.nextInt(256));
  final aesGcm = AesGcm.with256bits();
  final box = await aesGcm.encrypt(
    rawBytes,
    secretKey: sharedKey,
    nonce: nonce,
  );
  final combined = Uint8List.fromList([...box.cipherText, ...box.mac.bytes]);
  return EncryptedPayload(
    cipherTextBase64: base64Encode(combined),
    ivBase64: base64Encode(box.nonce),
  );
}

Future<Uint8List> _isolateDecryptBytesFromPeer(
  (String cipherTextBase64, String ivBase64, String receiverPrivJson, String senderPubBase64) args,
) async {
  final (cipherTextBase64, ivBase64, receiverPrivJson, senderPubBase64) = args;
  final sharedKey = await _deriveSharedAesKeyInWorker(
    localPrivateKeyJson: receiverPrivJson,
    remotePublicKeyBase64: senderPubBase64,
  );
  final combined = base64Decode(cipherTextBase64);
  if (combined.length < 16) {
    throw const FormatException('Invalid AEAD payload');
  }
  final cipherText = combined.sublist(0, combined.length - 16);
  final macBytes = combined.sublist(combined.length - 16);
  final nonce = base64Decode(ivBase64);
  final aesGcm = AesGcm.with256bits();
  final clearBytes = await aesGcm.decrypt(
    SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes)),
    secretKey: sharedKey,
  );
  return Uint8List.fromList(clearBytes);
}

Future<SecretKey> _deriveSharedAesKeyInWorker({
  required String localPrivateKeyJson,
  required String remotePublicKeyBase64,
}) async {
  final privMap = jsonDecode(localPrivateKeyJson) as Map<String, dynamic>;
  final localPrivBytes = base64Decode(privMap['d'] as String);
  final localPubBytes = base64Decode(privMap['p'] as String);
  final remotePubBytes = base64Decode(remotePublicKeyBase64);

  final localPair = SimpleKeyPairData(
    localPrivBytes,
    publicKey: SimplePublicKey(localPubBytes, type: KeyPairType.x25519),
    type: KeyPairType.x25519,
  );
  final remotePub = SimplePublicKey(remotePubBytes, type: KeyPairType.x25519);

  final x25519 = X25519();
  final shared = await x25519.sharedSecretKey(
    keyPair: localPair,
    remotePublicKey: remotePub,
  );
  final digest = await Sha256().hash(await shared.extractBytes());
  return SecretKey(digest.bytes);
}

class CryptoService {
  static final _random = Random.secure();

  static String generateSaltBase64() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    return base64Encode(bytes);
  }

  static Future<String> hashPassword(String password, String saltBase64) async {
    try {
      return await Isolate.run(() => _isolateHashPassword((password, saltBase64)))
          .timeout(const Duration(milliseconds: 2500));
    } catch (_) {
      final digest = await Sha256().hash(utf8.encode('$saltBase64:$password'));
      return base64Encode(digest.bytes);
    }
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

  static Future<String> hashPinSha256(String pin, String saltBase64) async {
    final digest = await Sha256().hash(utf8.encode('$saltBase64::pin::$pin'));
    return base64Encode(digest.bytes);
  }

  static Future<bool> verifyPinSha256(
    String pin,
    String saltBase64,
    String expectedHashBase64,
  ) async {
    if (expectedHashBase64.isEmpty || saltBase64.isEmpty) return false;
    try {
      final computed = base64Decode(await hashPinSha256(pin, saltBase64));
      final expected = base64Decode(expectedHashBase64);
      if (computed.length != expected.length) return false;
      var diff = 0;
      for (var i = 0; i < computed.length; i++) {
        diff |= computed[i] ^ expected[i];
      }
      return diff == 0;
    } catch (_) {
      return false;
    }
  }

  static Future<EcKeyPairBundle> generateEcKeyPair() async {
    try {
      return await Isolate.run(() => _isolateGenerateX25519KeyPair(null))
          .timeout(const Duration(milliseconds: 2500));
    } catch (_) {
      return _isolateGenerateX25519KeyPair(null);
    }
  }

  static Future<EcKeyPairBundle> generateSigningKeyPair() async {
    try {
      return await Isolate.run(() => _isolateGenerateEd25519KeyPair(null))
          .timeout(const Duration(milliseconds: 2500));
    } catch (_) {
      return _isolateGenerateEd25519KeyPair(null);
    }
  }

  static String canonicalPacketSigningPayload({
    required String packetId,
    required String typeName,
    required String senderId,
    required String senderName,
    required String receiverId,
    required String groupId,
    required int timestamp,
    required String encryptedPayload,
    required String ackForPacketId,
    String? metadataJson,
  }) {
    return [
      'mc-sig-v1',
      packetId,
      typeName,
      senderId.trim().toLowerCase(),
      senderName.trim(),
      receiverId.trim().toLowerCase(),
      groupId.trim(),
      timestamp.toString(),
      encryptedPayload,
      ackForPacketId,
      metadataJson ?? '',
    ].join('|');
  }

  static Future<String> signEd25519({
    required String payload,
    required String privateKeyJson,
  }) async {
    if (privateKeyJson.isEmpty) return '';
    try {
      final map = jsonDecode(privateKeyJson) as Map<String, dynamic>;
      final privBytes = base64Decode(map['d'] as String);
      final pubBytes = base64Decode(map['p'] as String);
      final keyPair = SimpleKeyPairData(
        privBytes,
        publicKey: SimplePublicKey(pubBytes, type: KeyPairType.ed25519),
        type: KeyPairType.ed25519,
      );
      final signature = await Ed25519().sign(
        utf8.encode(payload),
        keyPair: keyPair,
      );
      return base64Encode(signature.bytes);
    } catch (_) {
      return '';
    }
  }

  static Future<bool> verifyEd25519({
    required String payload,
    required String signatureBase64,
    required String publicKeyBase64,
  }) async {
    if (signatureBase64.isEmpty || publicKeyBase64.isEmpty) return false;
    try {
      final sigBytes = base64Decode(signatureBase64);
      final pubBytes = base64Decode(publicKeyBase64);
      if (pubBytes.length != 32 || sigBytes.length != 64) return false;
      return await Ed25519().verify(
        utf8.encode(payload),
        signature: Signature(
          sigBytes,
          publicKey: SimplePublicKey(pubBytes, type: KeyPairType.ed25519),
        ),
      );
    } catch (_) {
      return false;
    }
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
    return Isolate.run(
      () => _isolateEncryptForPeer(
        (plaintext, senderPrivateKeyJson, receiverPublicKeyBase64),
      ),
    ).timeout(const Duration(seconds: 3));
  }

  static Future<String> decryptFromPeer({
    required String cipherTextBase64,
    required String ivBase64,
    required String receiverPrivateKeyJson,
    required String senderPublicKeyBase64,
  }) async {
    return Isolate.run(
      () => _isolateDecryptFromPeer(
        (cipherTextBase64, ivBase64, receiverPrivateKeyJson, senderPublicKeyBase64),
      ),
    ).timeout(const Duration(seconds: 3));
  }

  static Future<EncryptedPayload> encryptBytesForPeer({
    required Uint8List rawBytes,
    required String senderPrivateKeyJson,
    required String receiverPublicKeyBase64,
  }) async {
    return Isolate.run(
      () => _isolateEncryptBytesForPeer(
        (rawBytes, senderPrivateKeyJson, receiverPublicKeyBase64),
      ),
    ).timeout(const Duration(seconds: 5));
  }

  static Future<Uint8List> decryptBytesFromPeer({
    required String cipherTextBase64,
    required String ivBase64,
    required String receiverPrivateKeyJson,
    required String senderPublicKeyBase64,
  }) async {
    return Isolate.run(
      () => _isolateDecryptBytesFromPeer(
        (cipherTextBase64, ivBase64, receiverPrivateKeyJson, senderPublicKeyBase64),
      ),
    ).timeout(const Duration(seconds: 5));
  }
}
