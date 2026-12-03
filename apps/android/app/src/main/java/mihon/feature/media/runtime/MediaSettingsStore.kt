package mihon.feature.media.runtime

import android.content.SharedPreferences
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import androidx.core.content.edit
import kotlinx.serialization.json.JsonElement
import java.security.KeyStore
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * One media source's setting values (the keys its `getSettings()` declared), as JSON values. Secrets are stored
 * encrypted and only decrypted into the source's `__settings` when it loads.
 */
interface MediaSettingsStore {
    fun values(): Map<String, JsonElement>
    fun set(key: String, value: JsonElement?, secret: Boolean)
    fun clear()
}

/** For tests and sources that should forget their settings. */
class InMemoryMediaSettingsStore : MediaSettingsStore {
    private val map = LinkedHashMap<String, JsonElement>()

    @Synchronized
    override fun values(): Map<String, JsonElement> = map.toMap()

    @Synchronized
    override fun set(key: String, value: JsonElement?, secret: Boolean) {
        if (value == null) map.remove(key) else map[key] = value
    }

    @Synchronized
    override fun clear() = map.clear()
}

/** Encrypts setting secrets at rest. */
interface MediaSecretCipher {
    fun encrypt(plain: String): String
    fun decrypt(encrypted: String): String
}

/** Values as JSON text in [preferences]; secret values go through [cipher] first. */
class SharedPreferencesMediaSettingsStore(
    private val preferences: SharedPreferences,
    private val cipher: MediaSecretCipher,
) : MediaSettingsStore {

    override fun values(): Map<String, JsonElement> = preferences.all.mapNotNull { (name, raw) ->
        val text = raw as? String ?: return@mapNotNull null
        when {
            name.startsWith(VALUE) -> name.removePrefix(VALUE) to text
            name.startsWith(SECRET) -> name.removePrefix(SECRET) to
                (runCatching { cipher.decrypt(text) }.getOrNull() ?: return@mapNotNull null)
            else -> null
        }
    }.mapNotNull { (key, json) -> runCatching { key to mediaJson.parseToJsonElement(json) }.getOrNull() }.toMap()

    override fun set(key: String, value: JsonElement?, secret: Boolean) {
        preferences.edit {
            remove(VALUE + key)
            remove(SECRET + key)
            if (value != null) {
                if (secret) {
                    putString(
                        SECRET + key,
                        cipher.encrypt(value.toString()),
                    )
                } else {
                    putString(VALUE + key, value.toString())
                }
            }
        }
    }

    override fun clear() = preferences.edit { clear() }

    private companion object {
        const val VALUE = "value."
        const val SECRET = "secret."
    }
}

/** AES-256-GCM with a key that never leaves the Android Keystore. */
object AndroidKeystoreSecretCipher : MediaSecretCipher {
    private const val ALIAS = "shiori_media_source_settings"
    private const val TRANSFORMATION = "AES/GCM/NoPadding"

    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return generator.generateKey()
    }

    override fun encrypt(plain: String): String {
        val cipher = Cipher.getInstance(TRANSFORMATION).apply { init(Cipher.ENCRYPT_MODE, key()) }
        val data = cipher.doFinal(plain.toByteArray())
        return Base64.getEncoder().encodeToString(cipher.iv + data)
    }

    override fun decrypt(encrypted: String): String {
        val bytes = Base64.getDecoder().decode(encrypted)
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes, 0, 12))
        return String(cipher.doFinal(bytes, 12, bytes.size - 12))
    }
}
