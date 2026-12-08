package com.example

import com.example.network.MeshPacket
import com.example.network.MeshPacketType
import com.example.network.MeshRouter
import com.example.network.MeshRoutingDecision
import com.example.network.RouteAdvertisement
import com.example.security.CryptoManager
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class MeshRouterAndCryptoTest {

    @Test
    fun `pbkdf2 password hashing verifies matching password and rejects wrong password`() {
        val salt = CryptoManager.generateSaltBase64()
        val hash = CryptoManager.hashPassword("wifi-mesh-pass".toCharArray(), salt)

        assertTrue(CryptoManager.verifyPassword("wifi-mesh-pass".toCharArray(), salt, hash))
        assertFalse(CryptoManager.verifyPassword("wrong-pass".toCharArray(), salt, hash))
    }

    @Test
    fun `ecdh aes-gcm encrypts for receiver and blocks intermediate repeater from decrypting`() {
        val aliceKeys = CryptoManager.generateEcKeyPair()
        val bobKeys = CryptoManager.generateEcKeyPair()
        val charlieKeys = CryptoManager.generateEcKeyPair()

        val encrypted = CryptoManager.encryptForPeer(
            plaintext = "Direct Wi-Fi relay check",
            senderPrivateKeyBase64 = aliceKeys.privateKeyBase64,
            receiverPublicKeyBase64 = charlieKeys.publicKeyBase64
        )

        val charlieDecrypted = CryptoManager.decryptFromPeer(
            cipherTextBase64 = encrypted.cipherTextBase64,
            ivBase64 = encrypted.ivBase64,
            receiverPrivateKeyBase64 = charlieKeys.privateKeyBase64,
            senderPublicKeyBase64 = aliceKeys.publicKeyBase64
        )
        assertEquals("Direct Wi-Fi relay check", charlieDecrypted)

        val bobCanDecrypt = runCatching {
            CryptoManager.decryptFromPeer(
                cipherTextBase64 = encrypted.cipherTextBase64,
                ivBase64 = encrypted.ivBase64,
                receiverPrivateKeyBase64 = bobKeys.privateKeyBase64,
                senderPublicKeyBase64 = aliceKeys.publicKeyBase64
            )
        }.isSuccess
        assertFalse(bobCanDecrypt)
    }

    @Test
    fun `meshtastic router decrements hopCount, forwards unseen packet, and drops duplicates`() {
        val bobRouter = MeshRouter()
        bobRouter.registerDirectLink("link_alice", "alice", "Alice", "pk_alice", "192.168.49.2")
        bobRouter.registerDirectLink("link_charlie", "charlie", "Charlie", "pk_charlie", "192.168.49.3")

        val packet = MeshPacket(
            packetId = "pkt-meshtastic-1",
            type = MeshPacketType.TEXT,
            senderId = "alice",
            senderName = "Alice",
            senderPublicKey = "pk_alice",
            receiverId = "charlie",
            hopCount = 5,
            maxHops = 5,
            visitedNodes = listOf("alice"),
            encryptedPayload = "cipher",
            iv = "iv"
        )

        val decision = bobRouter.handleIncomingPacket(
            fromLinkId = "link_alice",
            packet = packet,
            localUsername = "bob",
            meshExtenderEnabled = true,
            canRelayForBattery = true
        )
        assertTrue(decision is MeshRoutingDecision.ForwardPacket)
        val forward = decision as MeshRoutingDecision.ForwardPacket
        assertEquals(listOf("link_charlie"), forward.targetLinkIds)
        assertEquals(4, forward.forwardedPacket.hopCount)
        assertEquals(listOf("alice", "bob"), forward.forwardedPacket.visitedNodes)

        val duplicate = bobRouter.handleIncomingPacket(
            fromLinkId = "link_alice",
            packet = packet,
            localUsername = "bob",
            meshExtenderEnabled = true,
            canRelayForBattery = true
        )
        assertEquals(MeshRoutingDecision.DuplicateDropped, duplicate)
    }

    @Test
    fun `store and forward buffers packet when no other peer connected and drains on new link`() {
        val bobRouter = MeshRouter()
        bobRouter.registerDirectLink("link_alice", "alice", "Alice", "pk_alice", "192.168.49.2")

        val packet = MeshPacket(
            packetId = "pkt-saf-1",
            type = MeshPacketType.TEXT,
            senderId = "alice",
            senderName = "Alice",
            senderPublicKey = "pk_alice",
            receiverId = "charlie",
            hopCount = 3,
            maxHops = 3,
            visitedNodes = listOf("alice")
        )

        val blocked = bobRouter.handleIncomingPacket(
            fromLinkId = "link_alice",
            packet = packet,
            localUsername = "bob",
            meshExtenderEnabled = true,
            canRelayForBattery = true
        )
        assertTrue(blocked is MeshRoutingDecision.RelayBlocked)
        assertTrue((blocked as MeshRoutingDecision.RelayBlocked).storedForForward)

        // Later Charlie connects to Bob
        bobRouter.registerDirectLink("link_charlie", "charlie", "Charlie", "pk_charlie", "192.168.49.3")
        val drained = bobRouter.drainStoreAndForwardForNewLink("link_charlie")
        assertEquals(1, drained.size)
        assertEquals("pkt-saf-1", drained.first().packetId)
        assertEquals(2, drained.first().hopCount)
    }

    @Test
    fun `mesh extender toggle off blocks packet relaying and hello teaches multi-hop route`() {
        val aliceRouter = MeshRouter()
        val helloFromBob = MeshPacket(
            type = MeshPacketType.HELLO,
            senderId = "bob",
            senderName = "Bob",
            senderPublicKey = "pk_bob",
            receiverId = MeshPacket.BROADCAST_TARGET,
            routes = listOf(
                RouteAdvertisement(
                    peerId = "charlie",
                    displayName = "Charlie",
                    publicKeyBase64 = "pk_charlie",
                    hopsAway = 1,
                    viaNodeName = "Bob",
                    ipAddress = "192.168.49.3"
                )
            )
        )

        val helloDecision = aliceRouter.handleIncomingPacket(
            fromLinkId = "link_bob",
            packet = helloFromBob,
            localUsername = "alice",
            meshExtenderEnabled = true,
            canRelayForBattery = true
        )
        assertTrue(helloDecision is MeshRoutingDecision.HelloProcessed)
        val charlieRoute = aliceRouter.getRoute("charlie")
        assertEquals(2, charlieRoute?.hopCount)
        assertEquals("Bob", charlieRoute?.viaNodeName)

        val bobRouter = MeshRouter()
        bobRouter.registerDirectLink("link_charlie", "charlie", "Charlie", "pk_charlie", "192.168.49.3")
        val relayBlocked = bobRouter.handleIncomingPacket(
            fromLinkId = "link_alice",
            packet = MeshPacket(
                packetId = "pkt-off-1",
                type = MeshPacketType.TEXT,
                senderId = "alice",
                senderName = "Alice",
                senderPublicKey = "pk_alice",
                receiverId = "charlie",
                hopCount = 5
            ),
            localUsername = "bob",
            meshExtenderEnabled = false,
            canRelayForBattery = true
        )
        assertTrue(relayBlocked is MeshRoutingDecision.RelayBlocked)
    }
}
