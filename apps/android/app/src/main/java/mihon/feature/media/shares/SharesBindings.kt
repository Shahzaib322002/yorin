package mihon.feature.media.shares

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
import mihon.feature.media.servers.ServerHealth
import tachiyomi.core.common.preference.Preference
import tachiyomi.core.common.preference.PreferenceStore

@ContributesTo(AppScope::class)
@BindingContainer
object SharesBindings {

    @Provides
    @SingleIn(AppScope::class)
    fun providesShares(
        context: Context,
        network: NetworkHelper,
        preferenceStore: PreferenceStore,
        health: ServerHealth,
    ): Shares {
        // App state: backups never carry the share list (docs/MEDIA_SERVERS.md).
        val list = preferenceStore.getString(Preference.appStateKey("pref_media_shares"), "[]")
        val storage = object : Shares.Storage {
            override var shares: String
                get() = list.get()
                set(value) = list.set(value)
        }
        val store = context.getSharedPreferences("share_passwords", Context.MODE_PRIVATE)
        val passwords = object : Shares.Passwords {
            override fun get(sourceId: Long): String? = store.getString(sourceId.toString(), null)
                ?.let { runCatching { AndroidKeystoreSecretCipher.decrypt(it) }.getOrNull() }

            override fun put(sourceId: Long, password: String) =
                store.edit { putString(sourceId.toString(), AndroidKeystoreSecretCipher.encrypt(password)) }

            override fun remove(sourceId: Long) = store.edit { remove(sourceId.toString()) }
        }
        return Shares(OkHttpMediaHttp(network.client), storage, passwords, SmbBridge(), health)
    }
}
