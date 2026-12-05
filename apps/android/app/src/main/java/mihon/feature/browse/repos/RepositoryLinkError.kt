package mihon.feature.browse.repos

import android.content.Context
import dev.icerock.moko.resources.StringResource
import eu.kanade.tachiyomi.network.HttpException
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.i18n.MR
import java.io.IOException

/** Explains a repository link that an "Add a repository" field couldn't add, so adding never fails silently. */
object RepositoryLinkError {

    /**
     * True when the link answered but isn't a repository (an error status, a web page, data in no known format);
     * false for a connection problem, whose own message is worth showing.
     */
    fun isUnusableLink(error: Throwable): Boolean = when (error) {
        is HttpException -> true
        is IOException -> false
        else -> true
    }

    /** The message for a failed add; [hint] says what works in that field. */
    fun message(context: Context, error: Throwable, hint: StringResource): String {
        val unusable = context.stringResource(MR.strings.repo_link_unusable, context.stringResource(hint))
        return if (isUnusableLink(error)) unusable else error.message?.takeIf { it.isNotBlank() } ?: unusable
    }
}
