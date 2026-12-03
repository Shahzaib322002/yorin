package yorin.account

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.longOrNull
import java.net.URLDecoder
import java.net.URLEncoder
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64

enum class Provider(val id: String) { GOOGLE("google"), DISCORD("discord") }

/** The signed-in session. Kept encrypted on the device; never logged ([toString] hides the tokens). */
@Serializable
data class Session(
    val accessToken: String,
    val refreshToken: String,
    /** Unix ms. */
    val expiresAt: Long,
    val userId: String,
    val email: String? = null,
    /** The provider's name and picture, for the first paint before the profile loads. */
    val name: String? = null,
    val avatarUrl: String? = null,
) {
    fun needsRefresh(now: Long) = now >= expiresAt - REFRESH_MARGIN_MS

    override fun toString() = "Session(userId=$userId, expiresAt=$expiresAt)"

    companion object {
        /** Refresh this long before the access token expires. */
        const val REFRESH_MARGIN_MS = 60_000L

        /** From a GoTrue token answer (`access_token`, `refresh_token`, `expires_in` or `expires_at`, `user`). */
        fun from(body: JsonObject, now: Long): Session {
            val access = body.string("access_token")
            val refresh = body.string("refresh_token")
            if (access == null || refresh == null) throw AccountError.Invalid("The sign-in answer had no session")
            val expiresAt = body["expires_at"].primitiveOrNull()?.longOrNull?.times(1000)
                ?: body["expires_in"].primitiveOrNull()?.longOrNull?.let { now + it * 1000 }
                ?: (now + 3_600_000)
            val user = body["user"] as? JsonObject ?: throw AccountError.Invalid("The sign-in answer had no user")
            val meta = user["user_metadata"] as? JsonObject ?: JsonObject(emptyMap())
            fun meta(vararg keys: String) = keys.firstNotNullOfOrNull { meta.string(it)?.takeIf(String::isNotBlank) }
            return Session(
                accessToken = access,
                refreshToken = refresh,
                expiresAt = expiresAt,
                userId = user.string("id") ?: throw AccountError.Invalid("The sign-in answer had no user"),
                email = user.string("email"),
                name = meta("full_name", "name", "user_name"),
                avatarUrl = meta("avatar_url", "picture"),
            )
        }
    }
}

/** A PKCE pair (RFC 7636, S256). */
class Pkce(val verifier: String) {
    val challenge: String = b64url(MessageDigest.getInstance("SHA-256").digest(verifier.toByteArray()))

    companion object {
        fun create(): Pkce = Pkce(b64url(ByteArray(48).also { SecureRandom().nextBytes(it) }))

        fun b64url(bytes: ByteArray): String = Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)
    }
}

object AuthLinks {
    /** The page the browser opens. */
    fun authorizeUrl(base: String, provider: Provider, challenge: String): String =
        "${base.trimEnd('/')}/auth/v1/authorize?provider=${provider.id}&redirect_to=${enc(AccountConfig.REDIRECT)}" +
            "&code_challenge=$challenge&code_challenge_method=s256"

    fun isCallback(link: String) = link.trim().startsWith(AccountConfig.REDIRECT)

    /** The `code` of the redirect, from the query or the fragment, or the provider's error as [AccountError.Invalid]. */
    fun parseCallback(link: String): String {
        val params = params(link)
        params["code"]?.takeIf(String::isNotEmpty)?.let { return it }
        val reason = params["error_description"] ?: params["error"]
        throw AccountError.Invalid(reason?.let { "Sign-in didn't finish: $it" } ?: "The sign-in link has no code")
    }

    fun loginLink(code: String) = "${AccountConfig.LOGIN_LINK}?code=${enc(code)}"

    /** The code of a `yorin://login?code=…` link. */
    fun parseLoginLink(link: String): String? {
        val trimmed = link.trim()
        if (!trimmed.startsWith(AccountConfig.LOGIN_LINK)) return null
        val rest = trimmed.removePrefix(AccountConfig.LOGIN_LINK).removePrefix("/")
        if (!rest.startsWith("?")) return null
        return params(trimmed)["code"]?.takeIf { it.length in 20..64 }
    }

    private fun params(link: String): Map<String, String> {
        val parts = listOfNotNull(
            link.substringAfter('?', "").substringBefore('#').takeIf(String::isNotEmpty),
            link.substringAfter('#', "").takeIf(String::isNotEmpty),
        )
        return parts.flatMap { it.split('&') }
            .mapNotNull { pair ->
                val name = pair.substringBefore('=')
                if (name.isEmpty()) return@mapNotNull null
                URLDecoder.decode(name, "UTF-8") to URLDecoder.decode(pair.substringAfter('=', ""), "UTF-8")
            }
            .reversed()
            .toMap()
    }

    private fun enc(s: String) = URLEncoder.encode(s, "UTF-8")
}

internal fun JsonObject.obj(key: String): JsonObject? = runCatching { this[key]?.jsonObject }.getOrNull()
