package shiori.data.media

import shiori.domain.media.model.MediaCategory
import shiori.domain.media.model.MediaEpisode
import shiori.domain.media.model.MediaHistory
import shiori.domain.media.model.MediaKind
import shiori.domain.media.model.MediaTrack
import shiori.domain.media.model.Media as DomainMedia

internal fun Media.toDomain() = DomainMedia(
    id = id,
    kind = MediaKind.from(kind),
    sourceId = source_id,
    url = url,
    title = title,
    description = description,
    genre = genre.toGenreList(),
    status = status,
    thumbnailUrl = thumbnail_url,
    backgroundUrl = background_url,
    year = year?.toInt(),
    favorite = favorite,
    dateAdded = date_added,
    episodeFlags = episode_flags,
    viewerFlags = viewer_flags,
    updateStrategy = update_strategy,
    initialized = initialized,
    lastUpdate = last_update,
    parentId = parent_id,
    seasonNumber = season_number,
    fetchType = fetch_type,
    notes = notes,
)

internal fun Media_episode.toDomain() = MediaEpisode(
    id = id,
    mediaId = media_id,
    url = url,
    name = name,
    scanlator = scanlator,
    episodeNumber = episode_number,
    seasonNumber = season_number,
    sourceOrder = source_order,
    dateUpload = date_upload,
    dateFetch = date_fetch,
    seen = seen,
    bookmark = bookmark,
    filler = filler,
    positionMs = position_ms,
    durationMs = duration_ms,
    summary = summary,
    previewUrl = preview_url,
)

internal fun Media_history.toDomain() = MediaHistory(
    id = id,
    episodeId = episode_id,
    lastSeen = last_seen,
    watchDurationMs = watch_duration_ms,
)

internal fun Media_category.toDomain() = MediaCategory(
    id = id,
    name = name,
    order = order,
    flags = flags,
)

internal fun Media_track.toDomain() = MediaTrack(
    id = id,
    mediaId = media_id,
    trackerId = tracker_id,
    remoteId = remote_id,
    libraryId = library_id,
    title = title,
    lastEpisodeSeen = last_episode_seen,
    totalEpisodes = total_episodes,
    status = status,
    score = score,
    remoteUrl = remote_url,
    startDate = start_date,
    finishDate = finish_date,
    private = private_,
)

// The same comma-joined text the manga database uses for genres
internal fun List<String>.toGenreText(): String? = takeIf { it.isNotEmpty() }?.joinToString(", ")

internal fun String?.toGenreList(): List<String> =
    this?.split(", ")?.map { it.trim() }?.filter { it.isNotEmpty() }.orEmpty()
