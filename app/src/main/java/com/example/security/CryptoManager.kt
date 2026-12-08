package com.example.security

import android.util.Base64
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.MessageDigest
import java.security.PrivateKey
import java.security.PublicKey
import java.security.SecureRandom
import java.security.spec.ECGenParameterSpec
import java.security.spec.PKCS8EncodedKeySpec
import java.security.spec.X509EncodedKeySpec
import javax.crypto.Cipher
import javax.crypto.KeyAgreement
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

data class EcKeyPairEncoded(
    val publicKeyBase64: String,
    val privateKeyBase64: String
)

data class EncryptedPayload(
    val cipherTextBase64: String,
    val ivBase64: String
)

object CryptoManager {
    private const val PBKDF2_ALGORITHM = "PBKDF2WithHmacSHA256"
    private const val PBKDF2_ITERATIONS = 120_000
    private const val PBKDF2_KEY_BITS = 256
    private const val SALT_BYTES = 16
    private const val GCM_IV_BYTES = 12
    private const val GCM_TAG_BITS = 128

    private val secureRandom = SecureRandom()

    fun generateSaltBase64(): String {
        val salt = ByteArray(SALT_BYTES)
        secureRandom.nextBytes(salt)
        return Base64.encodeToString(salt, Base64.NO_WRAP)
    }

    fun hashPassword(password: CharArray, saltBase64: String): String {
        val salt = Base64.decode(saltBase64, Base64.NO_WRAP)
        val spec = PBEKeySpec(password, salt, PBKDF2_ITERATIONS, PBKDF2_KEY_BITS)
        return try {
            val factory = SecretKeyFactory.getInstance(PBKDF2_ALGORITHM)
            val hash = factory.generateSecret(spec).encoded
            Base64.encodeToString(hash, Base64.NO_WRAP)
        } finally {
            spec.clearPassword()
        }
    }

    fun verifyPassword(password: CharArray, saltBase64: String, expectedHashBase64: String): Boolean {
        val actualHash = Base64.decode(hashPassword(password, saltBase64), Base64.NO_WRAP)
        val expectedHash = Base64.decode(expectedHashBase64, Base64.NO_WRAP)
        return MessageDigest.isEqual(actualHash, expectedHash)
    }

    fun generateEcKeyPair(): EcKeyPairEncoded {
        val generator = KeyPairGenerator.getInstance("EC")
        generator.initialize(ECGenParameterSpec("secp256r1"), secureRandom)
        val keyPair = generator.generateKeyPair()
        return EcKeyPairEncoded(
            publicKeyBase64 = Base64.encodeToString(keyPair.public.encoded, Base64.NO_WRAP),
            privateKeyBase64 = Base64.encodeToString(keyPair.private.encoded, Base64.NO_WRAP)
        )
    }

    fun fingerprintOf(publicKeyBase64: String): String {
        if (publicKeyBase64.isBlank()) return "UNVERIFIED"
        val bytes = MessageDigest.getInstance("SHA-256")
            .digest(Base64.decode(publicKeyBase64, Base64.NO_WRAP))
        return bytes.take(8).joinToString(":") { "%02X".format(it) }
    }

    fun encryptForPeer(
        plaintext: String,
        senderPrivateKeyBase64: String,
        receiverPublicKeyBase64: String
    ): EncryptedPayload {
        val sharedAesKey = deriveSharedAesKey(senderPrivateKeyBase64, receiverPublicKeyBase64)
        val iv = ByteArray(GCM_IV_BYTES)
        secureRandom.nextBytes(iv)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, sharedAesKey, GCMParameterSpec(GCM_TAG_BITS, iv))
        val cipherBytes = cipher.doFinal(plaintext.toByteArray(Charsets.UTF_8))
        return EncryptedPayload(
            cipherTextBase64 = Base64.encodeToString(cipherBytes, Base64.NO_WRAP),
            ivBase64 = Base64.encodeToString(iv, Base64.NO_WRAP)
        )
    }

    fun decryptFromPeer(
        cipherTextBase64: String,
        ivBase64: String,
        receiverPrivateKeyBase64: String,
        senderPublicKeyBase64: String
    ): String {
        val sharedAesKey = deriveSharedAesKey(receiverPrivateKeyBase64, senderPublicKeyBase64)
        val iv = Base64.decode(ivBase64, Base64.NO_WRAP)
        val cipherBytes = Base64.decode(cipherTextBase64, Base64.NO_WRAP)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, sharedAesKey, GCMParameterSpec(GCM_TAG_BITS, iv))
        val plainBytes = cipher.doFinal(cipherBytes)
        return String(plainBytes, Charsets.UTF_8)
    }

    private fun deriveSharedAesKey(
        localPrivateKeyBase64: String,
        remotePublicKeyBase64: String
    ): SecretKeySpec {
        val keyFactory = KeyFactory.getInstance("EC")
        val privateKey: PrivateKey = keyFactory.generatePrivate(
            PKCS8EncodedKeySpec(Base64.decode(localPrivateKeyBase64, Base64.NO_WRAP))
        )
        val publicKey: PublicKey = keyFactory.generatePublic(
            X509EncodedKeySpec(Base64.decode(remotePublicKeyBase64, Base64.NO_WRAP))
        )
        val keyAgreement = KeyAgreement.getInstance("ECDH")
        keyAgreement.init(privateKey)
        keyAgreement.doPhase(publicKey, true)
        val sharedSecret = keyAgreement.generateSecret()
        val derivedKey = MessageDigest.getInstance("SHA-256").digest(sharedSecret)
        return SecretKeySpec(derivedKey, "AES")
    }
}
