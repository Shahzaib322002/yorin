package mihon.feature.media.runtime

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * `__mediaHost.aes(requestJSON)`: synchronous AES decryption with javax.crypto. CBC, CTR (128-bit big-endian counter,
 * `AES/CTR/NoPadding`) and ECB; PKCS#7 padding is removed and checked by hand so every mode reports bad padding the same.
 */
internal object MediaAes {

    fun handle(requestJson: String): String = try {
        val request = mediaJson.parseToJsonElement(requestJson).jsonObject
        reply("dataB64", Base64.getEncoder().encodeToString(decrypt(request)))
    } catch (e: Exception) {
        reply("error", e.message ?: e.toString())
    }

    fun decrypt(request: JsonObject): ByteArray {
        val op = request.string("op") ?: "decrypt"
        require(op == "decrypt") { "unsupported op $op" }
        val mode = request.string("mode")?.lowercase() ?: throw IllegalArgumentException("no mode")
        val key = hex(request.string("keyHex").orEmpty())
        require(key.size == 16 || key.size == 24 || key.size == 32) { "bad key length ${key.size * 8} bits" }
        val data = try {
            Base64.getDecoder().decode(request.string("dataB64").orEmpty())
        } catch (e: IllegalArgumentException) {
            throw IllegalArgumentException("dataB64 is not Base64")
        }
        val padding = request.string("padding") ?: "pkcs7"
        val secret = SecretKeySpec(key, "AES")
        return when (mode) {
            "cbc", "ecb" -> {
                require(data.size % 16 == 0) { "data is not a multiple of 16 bytes" }
                val cipher = Cipher.getInstance(if (mode == "cbc") "AES/CBC/NoPadding" else "AES/ECB/NoPadding")
                if (mode == "cbc") {
                    cipher.init(Cipher.DECRYPT_MODE, secret, IvParameterSpec(iv(request)))
                } else {
                    cipher.init(Cipher.DECRYPT_MODE, secret)
                }
                val plain = cipher.doFinal(data)
                if (padding == "none") plain else unpad(plain)
            }
            "ctr" -> {
                val cipher = Cipher.getInstance("AES/CTR/NoPadding")
                cipher.init(Cipher.DECRYPT_MODE, secret, IvParameterSpec(iv(request)))
                cipher.doFinal(data)
            }
            else -> throw IllegalArgumentException("unsupported mode $mode")
        }
    }

    private fun iv(request: JsonObject): ByteArray {
        val iv = hex(request.string("ivHex").orEmpty())
        require(iv.size == 16) { "the IV must be 16 bytes" }
        return iv
    }

    private fun unpad(plain: ByteArray): ByteArray {
        if (plain.isEmpty()) throw IllegalArgumentException("bad padding")
        val count = plain.last().toInt() and 0xff
        if (count == 0 || count > 16 || count > plain.size) throw IllegalArgumentException("bad padding")
        for (i in plain.size - count until plain.size) {
            if (plain[i].toInt() and 0xff != count) throw IllegalArgumentException("bad padding")
        }
        return plain.copyOf(plain.size - count)
    }

    private fun hex(text: String): ByteArray {
        require(text.length % 2 == 0 && text.all { it in '0'..'9' || it.lowercaseChar() in 'a'..'f' }) { "bad hex" }
        return ByteArray(text.length / 2) { text.substring(it * 2, it * 2 + 2).toInt(16).toByte() }
    }

    private fun reply(key: String, value: String) = buildJsonObject { put(key, JsonPrimitive(value)) }.toString()
}
