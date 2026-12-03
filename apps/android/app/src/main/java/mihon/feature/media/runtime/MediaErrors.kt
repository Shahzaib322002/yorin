package mihon.feature.media.runtime

/** Everything a media source call or load can fail with. */
sealed class MediaSourceException(message: String, cause: Throwable? = null) : Exception(message, cause)

/**
 * A site answered with a Cloudflare or captcha check. Never solved automatically (the house rule): offer the app's
 * WebView for [url] and, once the user has passed it, call [MediaSourceHost.challengePassed] and retry.
 */
class ChallengeRequired(val url: String, val host: String) :
    MediaSourceException("$host is showing a Cloudflare or captcha check")

/** The source's own failure: `<Source name> <method> failed: <message>`, with the JS stack in [details]. */
class SourceError(message: String, val details: String? = null) : MediaSourceException(message)

/** A call that took longer than the host allows. */
class MediaCallTimeout(val method: String, val timeoutMs: Long) :
    MediaSourceException("$method took longer than ${timeoutMs / 1000} s")

/** The script could not be loaded: syntax error, not a media source, newer mediaApi, or a failed check. */
class MediaLoadException(message: String, cause: Throwable? = null) : MediaSourceException(message, cause)

/** A downloaded script does not match the SHA-256 its repository published. */
class MediaChecksumException(val expected: String, val actual: String) :
    MediaSourceException("The downloaded source does not match the repository (expected $expected, got $actual)")

private const val CHALLENGE_PREFIX = "challenge: "

/** Maps an `invoke` error string (docs/MEDIA-HOST.md, Errors) to an exception. */
internal fun mediaInvokeError(error: String): MediaSourceException {
    if (error.startsWith(CHALLENGE_PREFIX)) {
        val host = error.removePrefix(CHALLENGE_PREFIX).substringBefore(' ').trim()
        if (host.isNotEmpty()) return ChallengeRequired("https://$host/", host)
    }
    val firstLine = error.substringBefore('\n')
    val details = error.substringAfter('\n', "").ifEmpty { null }
    return SourceError(firstLine, details)
}
