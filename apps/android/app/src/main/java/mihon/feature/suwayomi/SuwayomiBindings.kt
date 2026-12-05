package mihon.feature.suwayomi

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
import tachiyomi.core.common.preference.Preference
import tachiyomi.core.common.preference.PreferenceStore

@ContributesTo(AppScope::class)
@BindingContainer
object SuwayomiBindings {

    @Provides
    @SingleIn(AppScope::class)
    fun providesSuwayomiServers(
        context: Context,
        network: NetworkHelper,
        preferenceStore: PreferenceStore,
    ): SuwayomiServers {
        // App state: backups never carry the server list (docs/SUWAYOMI.md).
        val list = preferenceStore.getString(Preference.appStateKey("pref_suwayomi_servers"), "[]")
        val storage = object : SuwayomiServers.Storage {
            override var servers: String
                get() = list.get()
                set(value) = list.set(value)
        }
        val store = context.getSharedPreferences("suwayomi_passwords", Context.MODE_PRIVATE)
        val passwords = object : SuwayomiServers.Passwords {
            private fun key(serverId: Long) = "suwayomi.password.$serverId"

            override fun get(serverId: Long): String? = store.getString(key(serverId), null)
                ?.let { runCatching { AndroidKeystoreSecretCipher.decrypt(it) }.getOrNull() }

            override fun put(serverId: Long, password: String) =
                store.edit { putString(key(serverId), AndroidKeystoreSecretCipher.encrypt(password)) }

            override fun remove(serverId: Long) = store.edit { remove(key(serverId)) }
        }
        return SuwayomiServers(OkHttpMediaHttp(network.client), network.client, storage, passwords)
    }
}
