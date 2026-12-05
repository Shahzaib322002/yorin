package eu.kanade.tachiyomi.ui.player

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.text.Cue
import androidx.media3.common.text.CueGroup
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.cache.Cache
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.CacheKeyFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.hls.HlsMediaSource
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.MergingMediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import mihon.feature.media.core.AudioTrackRef
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamContainer
import mihon.feature.media.core.SubtitleCue
import okhttp3.OkHttpClient

/**
 * Media3 ExoPlayer behind [PlayerEngine]: HLS, MP4 and MKV, one data source per stream so its headers go on every
 * playlist, segment and key request. Subtitles are drawn by our own overlay: the text renderer stays off unless an
 * embedded track is picked, and then its cues go to the overlay through [EngineEvent.Cues] (no SubtitleView).
 */
@OptIn(UnstableApi::class)
class ExoEngine(
    private val context: Context,
    private val client: OkHttpClient,
    private val offline: OfflineMedia? = null,
) : PlayerEngine {

    val player: ExoPlayer = ExoPlayer.Builder(context)
        .setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(C.USAGE_MEDIA)
                .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
                .build(),
            true,
        )
        .setHandleAudioBecomingNoisy(true)
        .setSeekBackIncrementMs(10_000)
        .setSeekForwardIncrementMs(10_000)
        .build()
        .apply {
            trackSelectionParameters = trackSelectionParameters.buildUpon()
                .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
                .build()
        }

    override val supportsMkv: Boolean = true

    override var listener: ((EngineEvent) -> Unit)? = null

    private var readySent = false

    /** The loaded stream's external audio, in the order merged after the video (track group ids "1:…", "2:…"). */
    private var externalAudio: List<AudioTrackRef> = emptyList()

    private var metadata: MediaMetadata = MediaMetadata.EMPTY

    override fun describe(title: String, subtitle: String?, artworkUrl: String?) {
        metadata = MediaMetadata.Builder()
            .setTitle(subtitle ?: title)
            .setArtist(title)
            .setDisplayTitle(subtitle ?: title)
            .apply { artworkUrl?.let { setArtworkUri(android.net.Uri.parse(it)) } }
            .build()
    }

    private val playerListener = object : Player.Listener {
        override fun onPlaybackStateChanged(playbackState: Int) {
            when (playbackState) {
                Player.STATE_READY -> {
                    listener?.invoke(EngineEvent.Buffering(false))
                    if (!readySent) {
                        readySent = true
                        listener?.invoke(EngineEvent.Ready)
                    }
                }
                // Only a wait when playback is wanted: ExoPlayer also buffers while paused (a seek, the return from
                // the background, a load that starts paused), and that is no reason for a spinner or a stall.
                Player.STATE_BUFFERING -> listener?.invoke(EngineEvent.Buffering(player.playWhenReady))
                Player.STATE_ENDED -> listener?.invoke(EngineEvent.Ended)
                Player.STATE_IDLE -> Unit
            }
        }

        override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
            if (player.playbackState == Player.STATE_BUFFERING) listener?.invoke(EngineEvent.Buffering(playWhenReady))
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) {
            listener?.invoke(EngineEvent.PlayingChanged(isPlaying))
        }

        override fun onPlayerError(error: PlaybackException) {
            listener?.invoke(EngineEvent.Error(describe(error)))
        }

        override fun onTracksChanged(tracks: Tracks) {
            listener?.invoke(trackEvent(tracks))
        }

        override fun onCues(cueGroup: CueGroup) {
            val cues = cueGroup.cues.mapNotNull(::subtitleCue)
            listener?.invoke(EngineEvent.Cues(player.currentPosition, cues))
        }

        override fun onVideoSizeChanged(videoSize: VideoSize) {
            if (videoSize.width > 0 && videoSize.height > 0) {
                val width = (videoSize.width * videoSize.pixelWidthHeightRatio).toInt()
                listener?.invoke(EngineEvent.VideoSize(width, videoSize.height))
            }
        }
    }

    init {
        player.addListener(playerListener)
    }

    override fun load(stream: MediaStream, startPositionMs: Long) {
        readySent = false
        val online = streamDataSourceFactory(context, client, stream)
        val downloadId = stream.downloadId
        val downloaded = downloadId?.let { id -> offline?.mediaItem(id) }
        // A downloaded copy is read from the download cache; the network is only the fallback for a missing piece.
        val factory = if (downloaded != null && offline != null && downloadId != null) {
            CacheDataSource.Factory()
                .setCache(offline.cache)
                .setCacheKeyFactory(OfflineMedia.cacheKeys(downloadId))
                .setUpstreamDataSourceFactory(online)
                .setCacheWriteDataSinkFactory(null)
        } else {
            online
        }
        val item = downloaded?.buildUpon()?.setMediaMetadata(metadata)?.build() ?: MediaItem.Builder()
            .setUri(stream.url)
            .setMediaMetadata(metadata)
            .apply {
                when (stream.container) {
                    StreamContainer.HLS -> setMimeType(MimeTypes.APPLICATION_M3U8)
                    StreamContainer.MKV -> setMimeType(MimeTypes.VIDEO_MATROSKA)
                    StreamContainer.MP4 -> setMimeType(MimeTypes.VIDEO_MP4)
                    StreamContainer.UNKNOWN -> Unit
                }
            }
            .build()
        val video: MediaSource = if (stream.container == StreamContainer.HLS) {
            HlsMediaSource.Factory(factory).setAllowChunklessPreparation(true).createMediaSource(item)
        } else {
            ProgressiveMediaSource.Factory(factory).createMediaSource(item)
        }
        // Audio served apart from the video (Aniyomi sources) joins it as selectable tracks.
        externalAudio = if (downloaded == null) stream.audioTracks else emptyList()
        val source = if (externalAudio.isEmpty()) {
            video
        } else {
            MergingMediaSource(true, video, *externalAudio.map { audioSource(online, it) }.toTypedArray())
        }
        // A fresh source starts on Auto with the default audio.
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
            .clearOverridesOfType(C.TRACK_TYPE_VIDEO)
            .clearOverridesOfType(C.TRACK_TYPE_AUDIO)
            .clearOverridesOfType(C.TRACK_TYPE_TEXT)
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
            .build()
        player.setMediaSource(source, startPositionMs.coerceAtLeast(0))
        player.prepare()
        player.playWhenReady = true
    }

    private fun audioSource(factory: DataSource.Factory, track: AudioTrackRef): MediaSource {
        val item = MediaItem.fromUri(track.url)
        return if (StreamContainer.sniff(track.url) == StreamContainer.HLS) {
            HlsMediaSource.Factory(factory).setAllowChunklessPreparation(true).createMediaSource(item)
        } else {
            ProgressiveMediaSource.Factory(factory).createMediaSource(item)
        }
    }

    override fun play() {
        if (player.playbackState == Player.STATE_ENDED) player.seekTo(0)
        player.play()
    }

    override fun pause() = player.pause()

    override fun seekTo(positionMs: Long) = player.seekTo(positionMs.coerceAtLeast(0))

    override fun setSpeed(speed: Float) = player.setPlaybackSpeed(speed)

    override fun selectQuality(height: Int?) {
        val builder = player.trackSelectionParameters.buildUpon().clearOverridesOfType(C.TRACK_TYPE_VIDEO)
        if (height != null) {
            player.currentTracks.groups
                .filter { it.type == C.TRACK_TYPE_VIDEO }
                .firstNotNullOfOrNull { group ->
                    (0 until group.length)
                        .filter { group.isTrackSupported(it) && group.getTrackFormat(it).height == height }
                        .maxByOrNull { group.getTrackFormat(it).bitrate }
                        ?.let { TrackSelectionOverride(group.mediaTrackGroup, it) }
                }
                ?.let { builder.setOverrideForType(it) }
        }
        player.trackSelectionParameters = builder.build()
    }

    override fun selectAudio(id: String?) {
        val builder = player.trackSelectionParameters.buildUpon().clearOverridesOfType(C.TRACK_TYPE_AUDIO)
        if (id != null) {
            player.currentTracks.groups.forEachIndexed { groupIndex, group ->
                if (group.type != C.TRACK_TYPE_AUDIO) return@forEachIndexed
                for (track in 0 until group.length) {
                    if (trackId(groupIndex, track) == id) {
                        builder.setOverrideForType(TrackSelectionOverride(group.mediaTrackGroup, track))
                    }
                }
            }
        }
        player.trackSelectionParameters = builder.build()
    }

    override fun selectText(id: String?) {
        val builder = player.trackSelectionParameters.buildUpon()
            .clearOverridesOfType(C.TRACK_TYPE_TEXT)
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, id == null)
        if (id != null) {
            player.currentTracks.groups.forEachIndexed { groupIndex, group ->
                if (group.type != C.TRACK_TYPE_TEXT) return@forEachIndexed
                for (track in 0 until group.length) {
                    if (trackId(groupIndex, track) == id) {
                        builder.setOverrideForType(TrackSelectionOverride(group.mediaTrackGroup, track))
                    }
                }
            }
        }
        player.trackSelectionParameters = builder.build()
    }

    override fun position(): PlayerPosition = PlayerPosition(
        positionMs = player.currentPosition,
        durationMs = player.duration.takeIf { it != C.TIME_UNSET && it > 0 } ?: 0,
        bufferedMs = player.bufferedPosition,
    )

    override fun isPlaying(): Boolean = player.isPlaying

    override fun stop() = player.stop()

    override fun release() {
        player.removeListener(playerListener)
        player.release()
    }

    private fun trackEvent(tracks: Tracks): EngineEvent.Tracks {
        val heights = sortedSetOf<Int>(compareByDescending { it })
        val bitrates = mutableMapOf<Int, Int>()
        val audio = mutableListOf<AudioOption>()
        val text = mutableListOf<TextTrackOption>()
        var selectedAudio: String? = null
        tracks.groups.forEachIndexed { groupIndex, group ->
            for (track in 0 until group.length) {
                if (!group.isTrackSupported(track)) continue
                val format = group.getTrackFormat(track)
                when (group.type) {
                    C.TRACK_TYPE_VIDEO -> if (format.height > 0) {
                        heights += format.height
                        bitrates[format.height] = maxOf(bitrates[format.height] ?: 0, format.bitrate)
                    }
                    C.TRACK_TYPE_AUDIO -> {
                        val id = trackId(groupIndex, track)
                        val external = externalAudio(group.mediaTrackGroup.id)
                        val language = external?.lang ?: format.language
                        val label = external?.label
                            ?: format.label
                            ?: language?.let { mihon.feature.media.core.MediaLanguage.displayName(it) }
                            ?: "Track ${audio.size + 1}"
                        audio += AudioOption(id, label, language)
                        if (group.isTrackSelected(track)) selectedAudio = id
                    }
                    C.TRACK_TYPE_TEXT -> {
                        val label = format.label
                            ?: format.language?.let { mihon.feature.media.core.MediaLanguage.displayName(it) }
                            ?: "Track ${text.size + 1}"
                        text += TextTrackOption(trackId(groupIndex, track), label, format.language)
                    }
                }
            }
        }
        val qualities = heights.map { QualityOption(it, "${it}p", bitrates[it] ?: 0) }
        return EngineEvent.Tracks(qualities, audio, selectedAudio, text)
    }

    private fun trackId(group: Int, track: Int) = "$group:$track"

    /** MergingMediaSource prefixes each source's track group ids with its index; 0 is the video. */
    private fun externalAudio(groupId: String): AudioTrackRef? {
        if (externalAudio.isEmpty()) return null
        val index = groupId.substringBefore(':', "").toIntOrNull() ?: return null
        return externalAudio.getOrNull(index - 1)
    }

    /** Text cues only; a cue placed in the upper half (line from the top) is drawn at the top. */
    private fun subtitleCue(cue: Cue): SubtitleCue? {
        val text = cue.text?.toString()?.trim()?.takeIf { it.isNotEmpty() } ?: return null
        val top = cue.line != Cue.DIMEN_UNSET && when (cue.lineType) {
            Cue.LINE_TYPE_FRACTION -> cue.line < 0.5f
            Cue.LINE_TYPE_NUMBER -> cue.line >= 0
            else -> false
        }
        return SubtitleCue(0, 0, text, top)
    }

    private fun describe(error: PlaybackException): String {
        val cause = error.cause
        val http = cause as? androidx.media3.datasource.HttpDataSource.InvalidResponseCodeException
        return when {
            http != null -> "HTTP ${http.responseCode}"
            else -> error.errorCodeName
        }
    }
}

/** Downloaded episodes as the player opens them: the download cache, and each download's item (URL, stream keys). */
@OptIn(UnstableApi::class)
interface OfflineMedia {
    val cache: Cache

    fun mediaItem(downloadId: String): MediaItem?

    companion object {
        /**
         * Cache keys of one download. Each download keeps its own copy, so deleting one never takes pieces another
         * download (or another attempt) shares by URL.
         */
        fun cacheKeys(downloadId: String): CacheKeyFactory =
            CacheKeyFactory { spec -> "$downloadId|${CacheKeyFactory.DEFAULT.buildCacheKey(spec)}" }
    }
}
