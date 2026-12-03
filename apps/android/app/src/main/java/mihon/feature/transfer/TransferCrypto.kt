package mihon.feature.transfer

import java.net.URI
import java.net.URLDecoder
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * AES-256-GCM for the phone → TV transfer. A sealed body is `nonce (12 bytes) || ciphertext || tag (16 bytes)`,
 * authenticated with the one-time token as associated data, so a body can't be replayed against another session.
 */
object TransferCrypto {
    const val KEY_BYTES = 32
    const val NONCE_BYTES = 12
    private const val TAG_BITS = 128
    private const val TOKEN_BYTES = 16

    private val random = SecureRandom()

    fun newKey(): ByteArray = ByteArray(KEY_BYTES).also(random::nextBytes)

    fun newToken(): String = base64Url(ByteArray(TOKEN_BYTES).also(random::nextBytes))

    fun aad(token: String): ByteArray = "yorin-transfer/v1:$token".encodeToByteArray()

    fun seal(key: ByteArray, token: String, plain: ByteArray): ByteArray {
        require(key.size == KEY_BYTES) { "Bad key" }
        val nonce = ByteArray(NONCE_BYTES).also(random::nextBytes)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(TAG_BITS, nonce))
        cipher.updateAAD(aad(token))
        return nonce + cipher.doFinal(plain)
    }

    /** Throws when the body was tampered with, sealed with another key or for another token. */
    fun open(key: ByteArray, token: String, sealed: ByteArray): ByteArray {
        require(key.size == KEY_BYTES) { "Bad key" }
        require(sealed.size > NONCE_BYTES + TAG_BITS / 8) { "Body too short" }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(
            Cipher.DECRYPT_MODE,
            SecretKeySpec(key, "AES"),
            GCMParameterSpec(TAG_BITS, sealed, 0, NONCE_BYTES),
        )
        cipher.updateAAD(aad(token))
        return cipher.doFinal(sealed, NONCE_BYTES, sealed.size - NONCE_BYTES)
    }

    fun base64Url(bytes: ByteArray): String = Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)

    fun fromBase64Url(text: String): ByteArray = Base64.getUrlDecoder().decode(text.trimEnd('='))
}

/** What the TV's QR code carries: `yorin-transfer://<ip>:<port>?t=<token>&k=<base64url key>&v=1`. */
data class TransferInvite(val host: String, val port: Int, val token: String, val key: ByteArray) {

    fun toUri(): String = "$SCHEME://$host:$port?t=$token&k=${TransferCrypto.base64Url(key)}&v=$VERSION"

    /** Where the phone posts the sealed payload. */
    fun endpoint(): String = "http://$host:$port$PATH"

    override fun equals(other: Any?): Boolean = other is TransferInvite && host == other.host &&
        port == other.port && token == other.token && key.contentEquals(other.key)

    override fun hashCode(): Int = host.hashCode() * 31 + port

    override fun toString(): String = "TransferInvite($host:$port)"

    companion object {
        const val SCHEME = "yorin-transfer"
        const val VERSION = 1
        const val PATH = "/transfer"
        const val TOKEN_HEADER = "X-Yorin-Token"

        /** Null for anything that isn't a version-1 Yorin transfer code. */
        fun parse(text: String): TransferInvite? = runCatching {
            val uri = URI(text.trim())
            if (uri.scheme != SCHEME) return null
            val host = uri.host?.takeIf { it.isNotBlank() } ?: return null
            val port = uri.port.takeIf { it in 1..65535 } ?: return null
            val query = uri.rawQuery.orEmpty().split('&').mapNotNull { part ->
                val i = part.indexOf('=')
                if (i <= 0) null else part.substring(0, i) to URLDecoder.decode(part.substring(i + 1), "UTF-8")
            }.toMap()
            if (query["v"] != VERSION.toString()) return null
            val token = query["t"]?.takeIf { it.isNotBlank() } ?: return null
            val key = query["k"]?.let(TransferCrypto::fromBase64Url)?.takeIf { it.size == TransferCrypto.KEY_BYTES }
                ?: return null
            TransferInvite(host, port, token, key)
        }.getOrNull()
    }
}
