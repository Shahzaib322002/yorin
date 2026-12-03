package eu.kanade.tachiyomi.data.track.simkl

import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map
import tachiyomi.core.common.preference.Preference
import tachiyomi.core.common.preference.PreferenceStore

/** The Simkl login (a private preference, never in backups), and sync bookkeeping. */
class SimklAccount(store: PreferenceStore) {
    private val accessToken = store.getString(Preference.privateKey("simkl_access_token"), "")
    val username = store.getString(Preference.privateKey("simkl_username"), "")

    private val lastActivity = store.getString(Preference.appStateKey("simkl_last_activity"), "")
    private val synced = store.getStringSet(Preference.appStateKey("simkl_synced_progress"), emptySet())

    val isLoggedIn: Boolean get() = accessToken.get().isNotBlank()

    val loggedInFlow: Flow<Boolean> get() = accessToken.changes().map { it.isNotBlank() }

    fun token(): String? = accessToken.get().takeIf { it.isNotBlank() }

    fun setToken(token: String) = accessToken.set(token)

    fun logout() {
        accessToken.delete()
        username.delete()
        lastActivity.delete()
        synced.delete()
    }

    var lastActivityValue: String
        get() = lastActivity.get()
        set(value) = lastActivity.set(value)

    /** `simklId` → `progress|status|rating` last sent or pulled, so only changes go out. */
    fun synced(simklId: Long): SimklSynced? = synced.get().firstNotNullOfOrNull { entry ->
        val parts = entry.split('=')
        if (parts.size != 2 || parts[0] != simklId.toString()) return@firstNotNullOfOrNull null
        SimklSynced.parse(parts[1])
    }

    fun setSynced(simklId: Long, value: SimklSynced) {
        val prefix = "$simklId="
        synced.set(synced.get().filterNot { it.startsWith(prefix) }.toSet() + "$prefix${value.encode()}")
    }
}

data class SimklSynced(val progress: Int?, val list: String?, val rating: Int?) {
    fun encode() = "${progress ?: ""}|${list.orEmpty()}|${rating ?: ""}"

    companion object {
        fun parse(value: String): SimklSynced? {
            val parts = value.split('|')
            if (parts.size != 3) return null
            return SimklSynced(parts[0].toIntOrNull(), parts[1].ifBlank { null }, parts[2].toIntOrNull())
        }
    }
}
