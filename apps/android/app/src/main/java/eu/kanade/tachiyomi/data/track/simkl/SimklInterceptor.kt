package eu.kanade.tachiyomi.data.track.simkl

import okhttp3.Interceptor
import okhttp3.Response

/** Adds the `client_id` / `app-name` / `app-version` parameters Simkl wants on every call, and the bearer token. */
class SimklInterceptor(
    private val clientId: String,
    private val appVersion: String,
    private val account: SimklAccount,
) : Interceptor {

    override fun intercept(chain: Interceptor.Chain): Response {
        val original = chain.request()
        val url = original.url.newBuilder()
            .setQueryParameter("client_id", clientId)
            .setQueryParameter("app-name", APP_NAME)
            .setQueryParameter("app-version", appVersion)
            .build()
        val builder = original.newBuilder()
            .url(url)
            .header("simkl-api-key", clientId)
            .header("User-Agent", "$APP_NAME/$appVersion")
            .header("Content-Type", "application/json")
        val token = account.token()
        val public = original.url.encodedPath.startsWith("/oauth") || original.url.encodedPath.startsWith("/search/")
        if (token != null && !public) builder.header("Authorization", "Bearer $token")
        return chain.proceed(builder.build())
    }

    companion object {
        const val APP_NAME = "yorin"
    }
}
