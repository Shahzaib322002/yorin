package eu.kanade.tachiyomi.ui.player

import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.SubtitleCue

/** What the view model needs from a playback engine; [ExoEngine] in the app, a fake in tests. */
interface PlayerEngine {
    /** Whether MKV can be opened (ExoPlayer: yes). */
    val supportsMkv: Boolean

    var listener: ((EngineEvent) -> Unit)?

    /** Replaces whatever is loaded with [stream], starting at [startPositionMs], and plays. */
    fun load(stream: MediaStream, startPositionMs: Long)

    fun play()

    fun pause()

    fun seekTo(positionMs: Long)

    fun setSpeed(speed: Float)

    /** Locks video to [height], or Auto for null. */
    fun selectQuality(height: Int?)

    /** Selects an audio track by [AudioOption.id], or the default for null. */
    fun selectAudio(id: String?)

    /** Turns on an embedded subtitle track by [TextTrackOption.id] (its cues come as [EngineEvent.Cues]), or off. */
    fun selectText(id: String?) = Unit

    /** Current position, duration (0 when unknown) and buffered position. */
    fun position(): PlayerPosition

    fun isPlaying(): Boolean

    fun stop()

    fun release()

    /** Title, subtitle and artwork for the media session (lock screen, notification). */
    fun describe(title: String, subtitle: String?, artworkUrl: String?) = Unit
}

sealed interface EngineEvent {
    /** The stream is ready to play (first time for this load). */
    data object Ready : EngineEvent

    data class Buffering(val buffering: Boolean) : EngineEvent

    data class PlayingChanged(val playing: Boolean) : EngineEvent

    data object Ended : EngineEvent

    data class Error(val message: String) : EngineEvent

    data class Tracks(
        val qualities: List<QualityOption>,
        val audio: List<AudioOption>,
        val selectedAudio: String?,
        val text: List<TextTrackOption> = emptyList(),
    ) : EngineEvent

    data class VideoSize(val width: Int, val height: Int) : EngineEvent

    /** The selected embedded subtitle track shows [cues] from media time [atMs] on. */
    data class Cues(val atMs: Long, val cues: List<SubtitleCue>) : EngineEvent
}

/** A subtitle track inside the stream (HLS rendition, MKV track). */
data class TextTrackOption(val id: String, val label: String, val language: String?)
