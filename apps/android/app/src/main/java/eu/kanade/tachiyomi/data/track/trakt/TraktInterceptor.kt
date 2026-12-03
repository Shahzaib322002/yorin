package eu.kanade.tachiyomi.data.track.trakt

import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response

/**
 * Adds Trakt's API headers and the bearer token, refreshes the token shortly before it expires and once after a
 * 401. Refresh tokens are single use, so refreshing is serialised. OAuth calls on `auth.trakt.tv` get no bearer.
 */
class TraktInterceptor(
    private val clientId: String,
    private val account: TraktAccount,
    private val base: OkHttpClient,
    private val clock: () -> Long = System::currentTimeMillis,
) : Interceptor {

    override fun intercept(chain: Interceptor.Chain): Response {
        val original = chain.request()
        val api = original.url.host == "api.trakt.tv"
        var token = account.token()
        if (api && token != null && token.expiresAt - clock() < REFRESH_AHEAD_MS) token = refresh(token) ?: token
        val response = chain.proceed(authorized(original, if (api) token?.accessToken else null))
        if (!api || response.code != 401 || token == null) return response
        val refreshed = refresh(token) ?: return response
        response.close()
        return chain.proceed(authorized(original, refreshed.accessToken))
    }

    private fun authorized(request: Request, accessToken: String?) = request.newBuilder()
        .header("Content-Type", "application/json")
        .header("trakt-api-version", "2")
        .header("trakt-api-key", clientId)
        .apply { if (accessToken != null) header("Authorization", "Bearer $accessToken") }
        .build()

    @Synchronized
    private fun refresh(used: TraktToken): TraktToken? {
        // Another request may have refreshed while this one waited.
        account.token()?.takeIf { it.accessToken != used.accessToken }?.let { return it }
        if (used.refreshToken.isBlank()) return null
        val request = TraktRequests.refresh(clientId, used.refreshToken, account.loginRedirect.get())
        return runCatching {
            base.newCall(authorized(request, null)).execute().use { response ->
                if (!response.isSuccessful) return@use null
                TraktRequests.parseToken(response.body.string(), clock()).also(account::setToken)
            }
        }.getOrNull()
    }

    companion object {
        private const val REFRESH_AHEAD_MS = 24 * 60 * 60 * 1000L
    }
}
