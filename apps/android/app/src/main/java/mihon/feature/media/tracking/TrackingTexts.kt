package mihon.feature.media.tracking

import android.content.Context
import eu.kanade.tachiyomi.data.track.anime.AnimeStatus
import eu.kanade.tachiyomi.ui.player.PlayerNotice
import shiori.domain.media.model.MediaKind
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.i18n.MR

object TrackingTexts {

    fun text(context: Context, notice: TrackingNotice): String {
        val names = notice.trackerNames.joinToString(", ")
        tvText(context, notice, names)?.let { return it }
        return when (notice.kind) {
            TrackingNotice.Kind.UPDATED ->
                notice.episode
                    ?.let { context.stringResource(MR.strings.media_track_updated, names, it) }
                    ?: context.stringResource(MR.strings.media_track_updated_plain, names)
            TrackingNotice.Kind.QUEUED -> context.stringResource(MR.strings.media_track_queued, names)
            TrackingNotice.Kind.FAILED -> context.stringResource(MR.strings.media_track_failed, names)
            TrackingNotice.Kind.AUTH -> context.stringResource(MR.strings.media_track_auth, names)
            TrackingNotice.Kind.ASK -> context.stringResource(MR.strings.media_track_ask, names, notice.episode ?: 0)
        }
    }

    /** "Trakt updated · S1E5", "Trakt updated · Watched again", "Update Simkl to S2E1?". */
    private fun tvText(context: Context, notice: TrackingNotice, names: String): String? {
        if (notice.mediaKind != MediaKind.TV && notice.mediaKind != MediaKind.MOVIE) return null
        val label = notice.episode?.let { TvEpisodeCode.progressLabel(notice.mediaKind, it) }
            ?: context.stringResource(MR.strings.tv_track_watched)
        return when (notice.kind) {
            TrackingNotice.Kind.UPDATED -> when {
                notice.playAdded -> context.stringResource(MR.strings.tv_track_watched_again, names)
                else -> context.stringResource(MR.strings.tv_track_episode, names, label)
            }
            TrackingNotice.Kind.ASK -> context.stringResource(MR.strings.tv_track_ask, names, label)
            else -> null
        }
    }

    /** "AniList is at episode 7" / "Trakt is at S2E3". */
    fun catchUp(context: Context, catchUp: CatchUp): String =
        if (catchUp.kind == MediaKind.TV) {
            context.stringResource(
                MR.strings.tv_track_catch_up,
                catchUp.trackerName,
                TvEpisodeCode.label(catchUp.remoteProgress).orEmpty(),
            )
        } else {
            context.stringResource(MR.strings.media_track_catch_up, catchUp.trackerName, catchUp.remoteProgress)
        }

    /** The notice's button; [canLogIn] is false where Settings can't be opened (the player). */
    fun action(context: Context, notice: TrackingNotice, canLogIn: Boolean): String? = when (notice.kind) {
        TrackingNotice.Kind.UPDATED, TrackingNotice.Kind.QUEUED -> context.stringResource(MR.strings.media_track_undo)
        TrackingNotice.Kind.FAILED -> context.stringResource(MR.strings.media_track_retry)
        TrackingNotice.Kind.ASK -> context.stringResource(MR.strings.media_track_update)
        TrackingNotice.Kind.AUTH -> context.stringResource(MR.strings.media_track_log_in).takeIf { canLogIn }
    }

    fun playerNotice(context: Context, notice: TrackingNotice) = PlayerNotice(
        id = notice.id,
        text = text(context, notice),
        action = action(context, notice, canLogIn = false),
        error = notice.kind == TrackingNotice.Kind.FAILED || notice.kind == TrackingNotice.Kind.AUTH,
    )

    fun status(status: AnimeStatus?) = when (status) {
        AnimeStatus.WATCHING, null -> MR.strings.media_status_watching
        AnimeStatus.COMPLETED -> MR.strings.media_status_completed
        AnimeStatus.ON_HOLD -> MR.strings.media_status_on_hold
        AnimeStatus.DROPPED -> MR.strings.media_status_dropped
        AnimeStatus.PLAN_TO_WATCH -> MR.strings.media_status_plan_to_watch
        AnimeStatus.REWATCHING -> MR.strings.media_status_rewatching
    }
}
