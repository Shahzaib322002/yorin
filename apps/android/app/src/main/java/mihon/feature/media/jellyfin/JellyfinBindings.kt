package mihon.feature.media.jellyfin

import android.content.Context
import androidx.core.content.edit
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.BindingContainer
import dev.zacsweers.metro.ContributesTo
import dev.zacsweers.metro.Provides
import dev.zacsweers.metro.SingleIn
import eu.kanade.tachiyomi.BuildConfig
import eu.kanade.tachiyomi.network.NetworkHelper
import eu.kanade.tachiyomi.ui.player.OkHttpMediaHttp
import kotlinx.coroutines.CoroutineScope
import mihon.core.metro.AppCoroutineScope
import mihon.feature.media.runtime.AndroidKeystoreSecretCipher
import mihon.feature.media.servers.ServerHealth
import tachiyomi.core.common.preference.Preference
import tachiyomi.core.common.preference.PreferenceStore

@ContributesTo(AppScope::class)
@BindingContainer
object JellyfinBindings {

    /** Shared by the servers and the shares, so the Library reads one map. */
    @Provides
    @SingleIn(AppScope::class)
    fun providesServerHealth(): ServerHealth = ServerHealth()

    @Provides
    @SingleIn(AppScope::class)
    fun providesJellyfinServers(
        context: Context,
        network: NetworkHelper,
        preferenceStore: PreferenceStore,
        @AppCoroutineScope scope: CoroutineScope,
        health: ServerHealth,
    ): JellyfinServers {
        // App state: backups never carry the server list (docs/MEDIA_SERVERS.md).
        val serverList = preferenceStore.getString(Preference.appStateKey("pref_media_servers"), "[]")
        val device = preferenceStore.getString(Preference.appStateKey("jellyfin_device_id"), "")
        val storage = object : JellyfinServers.Storage {
            override var servers: String
                get() = serverList.get()
                set(value) = serverList.set(value)
            override var deviceId: String
                get() = device.get()
                set(value) = device.set(value)
        }
        val store = context.getSharedPreferences("jellyfin_tokens", Context.MODE_PRIVATE)
        val tokens = object : JellyfinServers.Tokens {
            override fun get(sourceId: Long): String? = store.getString(sourceId.toString(), null)
                ?.let { runCatching { AndroidKeystoreSecretCipher.decrypt(it) }.getOrNull() }

            override fun put(sourceId: Long, token: String) =
                store.edit { putString(sourceId.toString(), AndroidKeystoreSecretCipher.encrypt(token)) }

            override fun remove(sourceId: Long) = store.edit { remove(sourceId.toString()) }
        }
        return JellyfinServers(
            OkHttpMediaHttp(network.client),
            storage,
            tokens,
            BuildConfig.VERSION_NAME,
            scope,
            health,
        )
    }
}
