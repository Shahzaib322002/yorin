package mihon.feature.media.torbox

import android.content.Context
import androidx.core.content.edit
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.BindingContainer
import dev.zacsweers.metro.ContributesTo
import dev.zacsweers.metro.Provides
import dev.zacsweers.metro.SingleIn
import eu.kanade.tachiyomi.network.NetworkHelper
import eu.kanade.tachiyomi.ui.player.OkHttpMediaHttp
import mihon.feature.media.runtime.AndroidKeystoreSecretCipher
import okhttp3.logging.HttpLoggingInterceptor

@ContributesTo(AppScope::class)
@BindingContainer
object TorBoxBindings {

    @Provides
    @SingleIn(AppScope::class)
    fun providesTorBox(context: Context, network: NetworkHelper): TorBox {
        // Its own private file, encrypted with the Keystore: preference backups never carry it (docs/TORBOX.md).
        val store = context.getSharedPreferences("torbox_secure", Context.MODE_PRIVATE)
        val keys = object : TorBox.KeyStore {
            override fun get(): String? = store.getString(KEY, null)
                ?.let { runCatching { AndroidKeystoreSecretCipher.decrypt(it) }.getOrNull() }

            override fun put(key: String) = store.edit { putString(KEY, AndroidKeystoreSecretCipher.encrypt(key)) }

            override fun remove() = store.edit { remove(KEY) }
        }
        // Verbose logging prints URLs and headers: requestdl's URL and every other request's header hold the key.
        val client = network.client.newBuilder()
            .apply { networkInterceptors().removeAll { it is HttpLoggingInterceptor } }
            .build()
        return TorBox(OkHttpMediaHttp(client), keys)
    }

    private const val KEY = "api_key"
}
