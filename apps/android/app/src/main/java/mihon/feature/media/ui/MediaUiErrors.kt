package mihon.feature.media.ui

import android.content.Context
import mihon.feature.media.runtime.ChallengeRequired
import mihon.feature.media.runtime.MediaCallTimeout
import mihon.feature.media.runtime.MediaRepoFormatException
import mihon.feature.media.ui.detail.MediaSourceMissingException
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.i18n.MR

/** What to tell the user about a failed source or repository call. */
fun mediaErrorMessage(context: Context, error: Throwable): String = when (error) {
    is ChallengeRequired -> context.stringResource(MR.strings.media_error_challenge, error.host)
    is MediaCallTimeout -> context.stringResource(MR.strings.media_error_timeout)
    is MediaSourceMissingException -> context.stringResource(MR.strings.media_error_source_missing)
    is MediaRepoFormatException -> error.message.orEmpty()
    else -> error.message?.takeIf { it.isNotBlank() } ?: context.stringResource(MR.strings.media_error_generic)
}
