package mihon.feature.media.runtime

import android.content.Context
import java.security.MessageDigest

/**
 * The bundled `media-prelude.js` (assets/media/), a copy of the extension repo's `sdk/media/media-prelude.js`. Its
 * SHA-256 must equal the repo's pin for mediaApi 1; `scripts/sync-media-prelude.sh` copies both, and a unit test
 * checks them against [SHA256].
 */
object MediaPrelude {
    const val SHA256 = "4de60767692a73a7d5a96704f5aca515825f5ce299f03d6bdbe279868e7c3726"
    const val ASSET = "media/media-prelude.js"

    /** Returns [text] if it is the pinned prelude, else throws [MediaLoadException]. */
    fun verified(text: String): String {
        val actual = sha256(text.toByteArray())
        if (actual != SHA256) throw MediaLoadException("The bundled media prelude does not match its pin ($actual)")
        return text
    }

    fun fromAssets(context: Context): String =
        verified(context.assets.open(ASSET).use { it.readBytes().toString(Charsets.UTF_8) })

    internal fun sha256(data: ByteArray): String =
        MessageDigest.getInstance("SHA-256").digest(data).joinToString("") { "%02x".format(it) }
}
