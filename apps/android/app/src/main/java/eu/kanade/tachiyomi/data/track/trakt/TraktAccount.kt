package eu.kanade.tachiyomi.data.track.trakt

import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map
import tachiyomi.core.common.preference.Preference
import tachiyomi.core.common.preference.PreferenceStore

/**
 * The Trakt login and its sync bookkeeping. Tokens are private preferences, so backups never carry them; the
 * pending PKCE verifier and the last synced progress are app state.
 */
class TraktAccount(store: PreferenceStore) {
    private val accessToken = store.getString(Preference.privateKey("trakt_access_token"), "")
    private val refreshToken = store.getString(Preference.privateKey("trakt_refresh_token"), "")
    private val expiresAt = store.getLong(Preference.privateKey("trakt_expires_at"), 0)
    val username = store.getString(Preference.privateKey("trakt_username"), "")

    /** The redirect the login used; Trakt wants the same one on refresh. */
    val loginRedirect = store.getString(Preference.privateKey("trakt_login_redirect"), TraktRequests.REDIRECT)

    private val verifier = store.getString(Preference.appStateKey("trakt_pkce_verifier"), "")
    private val state = store.getString(Preference.appStateKey("trakt_pkce_state"), "")
    private val redirect = store.getString(Preference.appStateKey("trakt_pkce_redirect"), "")
    private val lastActivity = store.getString(Preference.appStateKey("trakt_last_activity"), "")

    /** `kind:traktId` → the progress code last sent or pulled, so a backward move removes only what it undoes. */
    private val synced = store.getStringSet(Preference.appStateKey("trakt_synced_progress"), emptySet())

    val isLoggedIn: Boolean get() = accessToken.get().isNotBlank()

    val loggedInFlow: Flow<Boolean> get() = accessToken.changes().map { it.isNotBlank() }

    fun token(): TraktToken? = accessToken.get().takeIf { it.isNotBlank() }
        ?.let { TraktToken(it, refreshToken.get(), expiresAt.get()) }

    fun setToken(token: TraktToken) {
        accessToken.set(token.accessToken)
        refreshToken.set(token.refreshToken)
        expiresAt.set(token.expiresAt)
    }

    fun logout() {
        accessToken.delete()
        refreshToken.delete()
        expiresAt.delete()
        username.delete()
        loginRedirect.delete()
        lastActivity.delete()
        synced.delete()
    }

    fun startLogin(verifier: String, state: String, redirect: String) {
        this.verifier.set(verifier)
        this.state.set(state)
        this.redirect.set(redirect)
    }

    /** The pending verifier and redirect, once; null when [state] doesn't match the login that was started. */
    fun takeLogin(state: String?): Pair<String, String>? {
        val verifier = verifier.get().takeIf { it.isNotBlank() } ?: return null
        if (state != null && state != this.state.get()) return null
        val redirect = redirect.get().ifBlank { TraktRequests.REDIRECT }
        this.verifier.delete()
        this.state.delete()
        return verifier to redirect
    }

    var lastActivityValue: String
        get() = lastActivity.get()
        set(value) = lastActivity.set(value)

    fun syncedProgress(key: String): Int? = synced.get().firstNotNullOfOrNull { entry ->
        entry.split('=').takeIf { it.size == 2 && it[0] == key }?.get(1)?.toIntOrNull()
    }

    fun setSyncedProgress(key: String, code: Int) {
        val prefix = "$key="
        synced.set(synced.get().filterNot { it.startsWith(prefix) }.toSet() + "$prefix$code")
    }
}
