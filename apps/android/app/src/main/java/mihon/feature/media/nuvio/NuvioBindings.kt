package mihon.feature.media.nuvio

import android.content.Context
import androidx.core.content.edit
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.BindingContainer
import dev.zacsweers.metro.ContributesTo
import dev.zacsweers.metro.Provides
import dev.zacsweers.metro.SingleIn
import eu.kanade.tachiyomi.network.NetworkHelper
import eu.kanade.tachiyomi.network.interceptor.CloudflareInterceptor
import logcat.LogPriority
import mihon.feature.media.runtime.AndroidKeystoreSecretCipher
import tachiyomi.core.common.util.system.logcat
import java.io.File

@ContributesTo(AppScope::class)
@BindingContainer
object NuvioBindings {

    @Provides
    @SingleIn(AppScope::class)
    fun providesNuvioPlugins(context: Context, network: NetworkHelper): NuvioPlugins {
        // As for media sources: the app's client without the Cloudflare solver, so nothing is solved for a plugin.
        val client = network.client.newBuilder()
            .apply { interceptors().removeAll { it is CloudflareInterceptor } }
            .build()
        fun asset(path: String) = context.assets.open(path).use { it.readBytes().decodeToString() }
        val prelude = lazy { asset("nuvio/prelude.js") }
        val cryptoJs = lazy { asset("nuvio/crypto-js.js") }
        val skyStream = lazy { asset("nuvio/skystream.js") }
        val environment = NuvioEnvironment(
            client = client,
            prelude = { prelude.value },
            cryptoJs = { cryptoJs.value },
            skyStream = { skyStream.value },
            log = { id, level, message ->
                val priority = when (level) {
                    "error" -> LogPriority.ERROR
                    "warn" -> LogPriority.WARN
                    else -> LogPriority.DEBUG
                }
                logcat(priority) { "[plugin.$id] $message" }
            },
        )
        val store = context.getSharedPreferences("nuvio_plugins", Context.MODE_PRIVATE)
        val keys = object : NuvioKeyStore {
            override fun get(): String? = store.getString(TMDB_KEY, null)
                ?.let { runCatching { AndroidKeystoreSecretCipher.decrypt(it) }.getOrNull() }

            override fun set(key: String?) = store.edit {
                if (key == null) remove(TMDB_KEY) else putString(TMDB_KEY, AndroidKeystoreSecretCipher.encrypt(key))
            }
        }
        return NuvioPlugins(File(context.filesDir, "nuvio-plugins"), client, environment, keys)
    }

    private const val TMDB_KEY = "tmdb_api_key"
}
