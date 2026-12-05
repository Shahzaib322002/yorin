package eu.kanade.tachiyomi.ui.player

import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import logcat.LogPriority
import mihon.feature.media.core.CueIndex
import mihon.feature.media.core.CustomSubtitleFile
import mihon.feature.media.core.EmbeddedCueTimeline
import mihon.feature.media.core.EpisodeCandidate
import mihon.feature.media.core.MediaLanguage
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.MirrorHealth
import mihon.feature.media.core.NextEpisodeRule
import mihon.feature.media.core.OnlineSubtitleFilter
import mihon.feature.media.core.P2PAttempts
import mihon.feature.media.core.P2PCandidate
import mihon.feature.media.core.P2PFailure
import mihon.feature.media.core.P2PRetryRule
import mihon.feature.media.core.P2PRetryStep
import mihon.feature.media.core.P2PStartRule
import mihon.feature.media.core.SameSourceRule
import mihon.feature.media.core.SkipLogic
import mihon.feature.media.core.SkipMode
import mihon.feature.media.core.SkipSegment
import mihon.feature.media.core.SkipType
import mihon.feature.media.core.StreamFailover
import mihon.feature.media.core.StreamKind
import mihon.feature.media.core.StreamPreferences
import mihon.feature.media.core.StreamProvider
import mihon.feature.media.core.StreamRanker
import mihon.feature.media.core.StreamTrait
import mihon.feature.media.core.SubDubChoice
import mihon.feature.media.core.SubtitleCat
import mihon.feature.media.core.SubtitleCue
import mihon.feature.media.core.SubtitleDocument
import mihon.feature.media.core.SubtitleParser
import mihon.feature.media.core.SubtitleRef
import mihon.feature.media.core.SubtitleSync
import mihon.feature.media.core.SubtitleSyncPlan
import mihon.feature.media.core.TorrentMagnet
import mihon.feature.media.core.TorrentSpace
import mihon.feature.media.core.TrackSelection
import mihon.feature.media.core.VideoFileHints
import mihon.feature.media.core.WatchProgressPolicy
import mihon.feature.media.core.isOffer
import mihon.feature.media.core.isP2pOffer
import mihon.feature.media.torrent.TorrentPatience
import mihon.feature.media.ui.detail.StreamGroups
import mihon.feature.titles.TitleKind
import tachiyomi.core.common.util.system.logcat
import kotlin.math.abs

/**
 * The player's brain, shared in behaviour with the iOS `PlayerModel`: stream ranking and failover, resume, progress
 * and watched writes, skip segments, up next, subtitles, quality/audio/source/kind switching.
 */
class PlayerViewModel(
    private val session: PlaybackSession,
    val engine: PlayerEngine,
    private var settings: PlayerSettings,
    private val subtitleFetcher: SubtitleFetcher,
    private val skipTimes: suspend (malId: Int, episode: Int, durationMs: Long) -> List<SkipSegment> =
        { _, _, _ -> emptyList() },
    /**
     * Subtitle add-ons (OpenSubtitles v3 and any others installed) by IMDb id; season and episode are null for a
     * movie, [VideoFileHints] are the playing stream's.
     */
    private val openSubtitles: suspend (
        imdbId: String,
        season: Int?,
        episode: Int?,
        file: VideoFileHints?,
    ) -> List<SubtitleRef> = { _, _, _, _ -> emptyList() },
    /** subtitlecat.com; null leaves it out of the panel. */
    private val subtitleCat: SubtitleCat? = null,
    private val clock: () -> Long = System::currentTimeMillis,
    private val mirrors: MirrorHealth = MirrorHealth.shared,
) : ViewModel() {

    private val _state = MutableStateFlow(
        PlayerState(
            title = session.title,
            titleKind = TitleKind.ANIME.takeIf { session.kind == PlayerMediaKind.ANIME },
            single = session.kind == PlayerMediaKind.MOVIE ||
                (session.kind == PlayerMediaKind.ANIME && session.episodes.size <= 1),
            artworkUrl = session.backdropUrl ?: session.posterUrl,
            logoUrl = session.logoUrl,
            description = session.description,
            episodes = session.episodes,
            fit = settings.defaultFit,
            subtitleLanguages = settings.subtitleLanguagesShown,
            openSubtitles = if (session.imdbId != null) OpenSubtitlesStatus.IDLE else OpenSubtitlesStatus.UNAVAILABLE,
            sourceChoices = session.sourceSwitch?.choices.orEmpty(),
            currentSource = session.sourceSwitch?.current,
        ),
    )
    val state: StateFlow<PlayerState> = _state.asStateFlow()

    private val _position = MutableStateFlow(PlayerPosition())

    /** Sampled every [TICK_MS]; only the seek bar and subtitle overlay watch it. */
    val position: StateFlow<PlayerPosition> = _position.asStateFlow()

    private val _cues = MutableStateFlow<List<SubtitleCue>>(emptyList())
    val cues: StateFlow<List<SubtitleCue>> = _cues.asStateFlow()

    /** The caller's notices over the video, e.g. a tracker update with Undo. */
    val notices: Flow<PlayerNotice?> get() = session.notices

    private val _restart = MutableStateFlow<PlaybackSession?>(null)

    /** The session to restart on after "Switch source for this show". */
    val restart: StateFlow<PlaybackSession?> = _restart.asStateFlow()

    private val _sourceUnavailable = MutableStateFlow(false)

    /** [PlaybackSession.onlySource] had nothing that played: the activity leaves for the title's Where to watch. */
    val sourceUnavailable: StateFlow<Boolean> = _sourceUnavailable.asStateFlow()

    /** "Switch source for this show": re-maps the show; the activity then restarts on the new source. */
    fun switchSource(key: String) {
        val switch = session.sourceSwitch ?: return
        val episode = _state.value.episode ?: return
        if (_state.value.switchingSource != null || key == switch.current) return
        val name = switch.choices.firstOrNull { it.key == key }?.name ?: return
        _state.update { it.copy(switchingSource = key) }
        viewModelScope.launch {
            try {
                _restart.value = switch.switch(key, episode)
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (_: mihon.feature.media.switcher.WatchNeedsChoice) {
                toast(PlayerToast.SourceNeedsChoice(name))
            } catch (_: Exception) {
                toast(PlayerToast.SourceNotFound(name, switch.currentName))
            } finally {
                _state.update { it.copy(switchingSource = null) }
            }
        }
    }

    fun noticeAction(notice: PlayerNotice) {
        viewModelScope.launch { session.onNoticeAction(notice) }
    }

    fun dismissNotice(notice: PlayerNotice) = session.onNoticeDismiss(notice)

    val doubleTapSeconds: Int get() = settings.doubleTapSeconds

    private var episode: PlayerEpisode = session.startEpisode

    /** Bumped on every stream load; work from an older load checks it and stops. */
    private var loadGeneration = 0
    private var readyThisLoad = false
    private var playedThisEpisode = false
    private var ranked: List<MediaStream> = emptyList()
    private val tried = mutableSetOf<String>()

    /** Whether [PlaybackSession.fallback] was already asked for this load. */
    private var fallbackAsked = false
    private var kind: StreamKind? = session.preferredKind
    private var pickedLabel: String? = session.rememberedLabel

    /** Until a stream starts, failover stays within this source (`PlaybackSession.onlySource`). */
    private var onlySource: String? = session.onlySource

    /** The binge group of the last stream that played: the next episode stays on the same release. */
    private var bingeGroup: String? = null

    /** The last stream that played: the next episode starts on the same provider and kind ([SameSourceRule]). */
    private var lastPlayed: StreamTrait? = null
    private var p2pAttempts = P2PAttempts()

    /** This episode's P2P add-on is done ([P2PRetryRule]): failover goes on without starting torrents on its own. */
    private var p2pDone = false
    private var torrentStartedAt = 0L
    private var loadStartMs = 0L

    /** Resume target not yet reached; blocks auto-skip and progress writes until playback gets there. */
    private var pendingResumeMs: Long? = null

    private var watchedFired = false
    private var historyFired = false
    private var upNextDismissed = false
    private val firedSkipStarts = mutableSetOf<Long>()
    private var aniSkipFetchedFor: String? = null
    private var aniSkipSegments: List<SkipSegment> = emptyList()
    private var tracksSeenThisLoad = false

    private var lastGoodMs = 0L
    private var lastGoodAt = 0L
    private var lastSavedMs = -1L
    private var lastSaveAt = 0L
    private var userSeeked = false
    private var lastPublishAt = 0L

    private var cueIndex: CueIndex? = null
    private var subtitleChoice: String? = null
    private var subtitlesOff = false
    private var rememberedSubtitle: String? = session.rememberedSubtitle
    private var rememberedAudio: String? = session.rememberedAudio
    private var userPickedSubtitle = false
    private var sourceOptions: List<SubtitleOption> = emptyList()
    private var embeddedOptions: List<SubtitleOption> = emptyList()
    private var openSubtitleOptions: List<SubtitleOption> = emptyList()
    private var subtitleCatOptions: List<SubtitleOption> = emptyList()
    private var customOptions: List<SubtitleOption> = emptyList()

    /** Loaded files by their option's ref URL (`custom:<n>`). */
    private val customDocuments = mutableMapOf<String, SubtitleDocument>()
    private var subtitleCatJob: Job? = null
    private var openSubtitlesFetchedFor: String? = null
    private val embeddedCues = EmbeddedCueTimeline()
    private var embeddedActive = false
    private var audioAppliedThisLoad = false

    private var syncCueA: SubtitleCue? = null
    private var syncTapA: Long? = null
    private var syncCueB: SubtitleCue? = null

    private var sleepTimer: SleepTimer? = null

    private class Prefetch(val episodeId: String, val kind: StreamKind?, val streams: List<MediaStream>, val atMs: Long)

    private var prefetched: Prefetch? = null
    private var prefetchStartedFor: String? = null

    private var resolveJob: Job? = null
    private var watchdogJob: Job? = null
    private var stallJob: Job? = null
    private var fallbackJob: Job? = null
    private var resumeJob: Job? = null
    private var upNextJob: Job? = null
    private var subtitleJob: Job? = null
    private var toastJob: Job? = null
    private var resumePillJob: Job? = null
    private var openSubtitlesJob: Job? = null
    private var prefetchJob: Job? = null
    private var torrentJob: Job? = null
    private var offerJob: Job? = null
    private var addonJob: Job? = null
    private var liveJob: Job? = null
    private val tickJob: Job

    init {
        engine.listener = ::onEngineEvent
        open(episode, keepPositionMs = null)
        tickJob = viewModelScope.launch {
            while (isActive) {
                delay(TICK_MS)
                tick()
            }
        }
    }

    // region Actions

    /** Settings changed in the player's More sheet or in Settings while playing. */
    fun updateSettings(settings: PlayerSettings) {
        this.settings = settings
        _state.update { it.copy(subtitleLanguages = settings.subtitleLanguagesShown) }
    }

    fun togglePlay() {
        val state = _state.value
        val waiting = state.phase == PlayerPhase.RESOLVING || state.phase == PlayerPhase.LOADING
        if (state.isPlaying || (state.playRequested && waiting)) pause() else play()
    }

    fun play() {
        if (_state.value.phase == PlayerPhase.FAILED) return retry()
        _state.update { it.copy(playRequested = true) }
        engine.play()
    }

    /** The engine's pause event writes the progress. Play shows from now on, whatever the engine still loads. */
    fun pause() {
        _state.update {
            it.copy(
                playRequested = false,
                phase = if (it.phase == PlayerPhase.BUFFERING) PlayerPhase.PAUSED else it.phase,
            )
        }
        stallJob?.cancel()
        engine.pause()
    }

    fun seekTo(positionMs: Long) {
        val duration = engine.position().durationMs
        val target = if (duration > 0) positionMs.coerceIn(0, duration) else positionMs.coerceAtLeast(0)
        pendingResumeMs = null
        engine.seekTo(target)
        userSeeked = true
        _position.update { it.copy(positionMs = target) }
        _state.update { it.copy(positionMs = target, resumePrompt = null) }
        saveProgress(force = true)
    }

    fun seekBy(deltaMs: Long) = seekTo(engine.position().positionMs + deltaMs)

    fun setRate(rate: Float) {
        engine.setSpeed(rate)
        _state.update { it.copy(rate = rate, boosting = false) }
    }

    /** Long-press 2×: held while [on], then the chosen rate comes back. */
    fun holdBoost(on: Boolean) {
        engine.setSpeed(if (on) PlayerGestures.LONG_PRESS_SPEED else _state.value.rate)
        _state.update { it.copy(boosting = on) }
    }

    fun selectQuality(height: Int?) {
        engine.selectQuality(height)
        _state.update { it.copy(selectedQuality = height) }
    }

    fun selectAudio(id: String?) {
        engine.selectAudio(id)
        _state.update { it.copy(selectedAudio = id) }
        val track = _state.value.audioTracks.firstOrNull { it.id == id } ?: return
        val key = TrackSelection.memoryKey(TrackSelection.Candidate(track.label, track.language))
        rememberedAudio = key
        session.onAudioChosen(key)
    }

    fun selectSubtitle(index: Int) {
        val options = _state.value.subtitles
        subtitlesOff = index !in options.indices
        subtitleChoice = options.getOrNull(index)?.label
        userPickedSubtitle = true
        val custom = options.getOrNull(index)?.origin == SubtitleOrigin.CUSTOM
        if (_state.value.activeStream?.kind != StreamKind.DUB && !custom) {
            val key = options.getOrNull(index)?.let { TrackSelection.memoryKey(candidate(it)) } ?: TrackSelection.OFF
            rememberedSubtitle = key
            session.onSubtitleChosen(key)
        }
        loadSubtitle(index)
    }

    /** Keyboard "C": off, or back to the best track. */
    fun toggleSubtitles() {
        val state = _state.value
        if (state.selectedSubtitle >= 0) return selectSubtitle(-1)
        val options = state.subtitles
        if (options.isEmpty()) return
        val preferred = TrackSelection.preferredIndex(options.map(::candidate), settings.preferredSubtitleLanguages)
        selectSubtitle(if (preferred >= 0) preferred else 0)
    }

    fun setSubtitleDelay(delayMs: Long) {
        _state.update { it.copy(subtitleDelayMs = delayMs) }
        refreshCues(engine.position().positionMs)
    }

    /** Delay and the sync's frame-rate correction back to none. */
    fun resetSubtitleTiming() {
        _state.update { it.copy(subtitleDelayMs = 0, subtitleSkew = 1.0) }
        refreshCues(engine.position().positionMs)
    }

    /** Lists OpenSubtitles results for this episode next to the source's tracks. */
    fun searchOpenSubtitles() = fetchOpenSubtitles(auto = false)

    /** Online results in every language, or only the "Subtitle languages". */
    fun setAllSubtitleLanguages(all: Boolean) {
        _state.update { it.copy(allSubtitleLanguages = all) }
        setOptions()
    }

    /** Asks SubtitleCat for this episode's releases (by title, plus SxxEyy for a show). */
    fun searchSubtitleCat() {
        val client = subtitleCat ?: return
        if (_state.value.subtitleCat.status == OpenSubtitlesStatus.LOADING) return
        val target = episode
        val number = target.number.takeIf { it > 0 && it == Math.floor(it) }?.toInt()
        val query = if (session.kind == PlayerMediaKind.MOVIE) {
            SubtitleCat.query(session.title, null, null)
        } else {
            SubtitleCat.query(session.title, target.season ?: 1, number)
        }
        _state.update { it.copy(subtitleCat = SubtitleCatState(OpenSubtitlesStatus.LOADING)) }
        subtitleCatJob?.cancel()
        subtitleCatJob = viewModelScope.launch {
            val releases = client.search(query).take(MAX_SUBTITLECAT_RELEASES)
            if (target.id != episode.id) return@launch
            val status = if (releases.isEmpty()) OpenSubtitlesStatus.EMPTY else OpenSubtitlesStatus.LOADED
            _state.update { it.copy(subtitleCat = SubtitleCatState(status, releases)) }
        }
    }

    /** Adds [release]'s languages to the list and selects the best one in a preferred language. */
    fun openSubtitleCatRelease(release: SubtitleCat.Release) {
        val client = subtitleCat ?: return
        val target = episode
        _state.update { it.copy(subtitleCat = it.subtitleCat.copy(opening = release.url)) }
        subtitleCatJob?.cancel()
        subtitleCatJob = viewModelScope.launch {
            val languages = client.languages(release)
            if (target.id != episode.id) return@launch
            val added = languages.map { language ->
                val ref = SubtitleRef(language.url, language.name, language.lang)
                SubtitleOption(ref, language.name, SubtitleOrigin.SUBTITLECAT)
            }.filter { new -> subtitleCatOptions.none { it.ref.url == new.ref.url } }
            subtitleCatOptions = subtitleCatOptions + added
            _state.update {
                it.copy(subtitleCat = it.subtitleCat.copy(opening = null, opened = it.subtitleCat.opened + release.url))
            }
            setOptions()
            if (added.isEmpty()) return@launch toast(PlayerToast.SubtitleFailed)
            val options = _state.value.subtitles
            val visible = added.filter { it in options }
            val best = TrackSelection.preferredIndex(visible.map(::candidate), settings.preferredSubtitleLanguages)
            visible.getOrNull(best.coerceAtLeast(0))?.let { selectSubtitle(options.indexOf(it)) }
        }
    }

    /** A file the viewer picked: listed as "Custom · <name>" and selected; false when it holds no subtitles. */
    suspend fun loadCustomSubtitle(name: String, bytes: ByteArray): Boolean {
        val document = withContext(Dispatchers.Default) {
            try {
                CustomSubtitleFile.parse(bytes)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                logcat(LogPriority.WARN, e) { "Player: custom subtitle $name failed" }
                null
            }
        } ?: return false
        val ref = SubtitleRef("custom:${++customCount}", CustomSubtitleFile.label(name))
        customDocuments[ref.url] = document
        customOptions = customOptions + SubtitleOption(ref, ref.label, SubtitleOrigin.CUSTOM)
        setOptions()
        selectSubtitle(_state.value.subtitles.indexOfFirst { it.ref.url == ref.url })
        return true
    }

    private var customCount = 0

    /** Starts two-tap sync on the next line of the current subtitle file. */
    fun startSubtitleSync() {
        val cues = cueIndex?.cues ?: return
        val state = _state.value
        val first = SubtitleSyncPlan.firstCue(
            cues,
            engine.position().positionMs,
            state.subtitleDelayMs,
            state.subtitleSkew,
        ) ?: return
        syncCueA = first
        syncTapA = null
        syncCueB = null
        _state.update { it.copy(subtitleSync = SubtitleSyncStep(1, first.text)) }
    }

    /** The user heard the line the sync step shows. */
    fun subtitleSyncTap() {
        val step = _state.value.subtitleSync ?: return
        val cueA = syncCueA ?: return
        val now = engine.position().positionMs
        if (step.step == 1) {
            syncTapA = now
            val second = cueIndex?.cues?.let { SubtitleSyncPlan.secondCue(it, cueA) }
            if (second == null) return applySync(SubtitleSync.solve(cueA.startMs, now, cueA.startMs, now))
            syncCueB = second
            _state.update { it.copy(subtitleSync = SubtitleSyncStep(2, second.text)) }
        } else {
            val cueB = syncCueB ?: return
            applySync(SubtitleSync.solve(cueA.startMs, syncTapA ?: return, cueB.startMs, now))
        }
    }

    /** Stops after the first tap: delay only. */
    fun finishSubtitleSync() {
        val cueA = syncCueA
        val tap = syncTapA
        if (cueA != null &&
            tap != null
        ) {
            applySync(SubtitleSync.solve(cueA.startMs, tap, cueA.startMs, tap))
        } else {
            cancelSubtitleSync()
        }
    }

    fun cancelSubtitleSync() {
        syncCueA = null
        syncTapA = null
        syncCueB = null
        _state.update { it.copy(subtitleSync = null) }
    }

    private fun applySync(result: SubtitleSync.Result) {
        syncCueA = null
        syncTapA = null
        syncCueB = null
        _state.update { it.copy(subtitleDelayMs = result.delayMs, subtitleSkew = result.skew, subtitleSync = null) }
        refreshCues(engine.position().positionMs)
    }

    fun setSleepMinutes(minutes: Int) = setSleep(SleepTimer.minutes(minutes, clock()))

    fun setSleepEndOfEpisode() = setSleep(SleepTimer.endOfEpisode())

    fun cancelSleepTimer() = setSleep(null)

    private fun setSleep(timer: SleepTimer?) {
        sleepTimer = timer
        _state.update { it.copy(sleepTimer = timer, sleepRemainingMs = timer?.remainingMs(clock())) }
    }

    /** "Undo" on the "Skipped intro" toast: back to the segment's start, which then only offers the pill. */
    fun undoSkip() {
        val segment = (_state.value.toast as? PlayerToast.Skipped)?.segment ?: return
        toastJob?.cancel()
        _state.update { it.copy(toast = null) }
        seekTo(segment.startMs)
    }

    /** Keyboard "S": the segment the pill offers. */
    fun skipCurrentSegment() {
        _state.value.skipPill?.let(::skipSegment)
    }

    /** Plays another stream of this episode from the current position. */
    fun selectStream(stream: MediaStream) {
        onlySource = null
        pickedLabel = stream.label
        tried.clear()
        playStream(stream, currentPositionForSwitch())
    }

    /**
     * Sub/dub switch: the title remembers it; a stream with both audio tracks changes track in place; otherwise the
     * source is asked again in the new kind (URLs expire) and playback continues at the current position.
     */
    fun switchKind(newKind: StreamKind) {
        if (newKind == currentKind()) return
        kind = newKind
        if (newKind == StreamKind.SUB || newKind == StreamKind.DUB) {
            session.onKindChosen(newKind)
            // A remembered audio language of the other kind would undo the switch on the next episode.
            rememberedAudio = null
            session.onAudioChosen("")
        }
        if (audioOffersBoth()) {
            SubDubChoice.audioTrack(audioCandidates(), newKind, dubLanguages())?.let(::selectAudioQuietly)
            subtitlesOff = false
            subtitleChoice = null
            userPickedSubtitle = false
            autoPickSubtitle()
            _state.update { it.copy(kind = currentKind()) }
            return
        }
        open(episode, keepPositionMs = currentPositionForSwitch())
    }

    /** What plays now: the selected audio of a stream with both, else the stream's kind, else the choice. */
    private fun currentKind(): StreamKind? {
        val state = _state.value
        if (audioOffersBoth()) {
            val track = audioCandidates().firstOrNull { it.id == state.selectedAudio }
            track?.let(SubDubChoice::kindOf)?.let { return it }
        }
        val stream = state.activeStream
        if (stream != null && !SubDubChoice.isMultiAudio(stream)) {
            val effective = SubDubChoice.effectiveKind(stream)
            if (effective != StreamKind.UNKNOWN) return effective
        }
        return kind
    }

    private fun audioCandidates(): List<SubDubChoice.AudioTrack> =
        _state.value.audioTracks.map { SubDubChoice.AudioTrack(it.id, it.language, it.label) }

    /** The loaded anime stream has the original audio and a dub: the quick switch changes track, not stream. */
    private fun audioOffersBoth(): Boolean =
        session.kind == PlayerMediaKind.ANIME && SubDubChoice.tracksOfferBoth(audioCandidates())

    /** Dub languages in order: the preferred subtitle languages (what the viewer reads), then English. */
    private fun dubLanguages(): List<String> =
        settings.preferredSubtitleLanguages.filterNot { MediaLanguage.matches(it, "ja") } + "en"

    private fun selectAudioQuietly(id: String) {
        if (id == _state.value.selectedAudio) return
        engine.selectAudio(id)
        _state.update { it.copy(selectedAudio = id) }
    }

    /** The kinds the episode offers for the switch: the streams', both when the source or the stream has both. */
    private fun availableKinds(streams: List<MediaStream>): List<StreamKind> {
        var kinds = SubDubChoice.offeredKinds(streams)
        if (session.offersSubAndDub || audioOffersBoth()) kinds = listOf(StreamKind.SUB, StreamKind.DUB)
        if (streams.any { it.kind == StreamKind.RAW }) kinds = kinds + StreamKind.RAW
        return kinds
    }

    /**
     * The streams for [target] in the chosen kind. When the source has none of that kind (or fails on it), the other
     * kind's come back with that kind, for the "Dub not available for this episode, playing Sub" toast.
     */
    private suspend fun resolveStreams(target: PlayerEpisode): Pair<List<MediaStream>, StreamKind?> {
        val byKind = session.resolveKind ?: return session.resolve(target) to null
        val wanted = kind
        if (wanted != StreamKind.SUB && wanted != StreamKind.DUB) return byKind(target, wanted) to null
        var firstError: Exception? = null
        try {
            val list = byKind(target, wanted)
            if (list.isNotEmpty()) return list to null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            firstError = e
        }
        val other = if (wanted == StreamKind.DUB) StreamKind.SUB else StreamKind.DUB
        val list = try {
            byKind(target, other)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            emptyList()
        }
        if (list.isEmpty()) {
            firstError?.let { throw it }
            return emptyList<MediaStream>() to null
        }
        return list to other
    }

    fun playEpisode(target: PlayerEpisode) {
        if (target.id == episode.id && _state.value.phase != PlayerPhase.FAILED) return
        open(target, keepPositionMs = null)
    }

    fun next() {
        nextEpisode(skipFiller = false)?.let(::playEpisode)
    }

    fun previous() {
        val ordered = orderedEpisodes()
        val index = ordered.indexOfFirst { it.id == episode.id }
        ordered.getOrNull(index - 1)?.let(::playEpisode)
    }

    fun skipSegment(segment: SkipSegment) {
        firedSkipStarts += segment.startMs
        seekTo(segment.endMs)
        _state.update { it.copy(skipPill = null) }
    }

    fun playUpNext() {
        val target = _state.value.upNext?.episode ?: return
        upNextJob?.cancel()
        playEpisode(target)
    }

    fun cancelUpNext() {
        upNextJob?.cancel()
        upNextDismissed = true
        _state.update { it.copy(upNext = null) }
    }

    fun startOver() {
        resumePillJob?.cancel()
        seekTo(0)
        _state.update { it.copy(resumePrompt = null) }
    }

    fun dismissResume() {
        resumePillJob?.cancel()
        _state.update { it.copy(resumePrompt = null) }
    }

    fun setFit(fit: PlayerFit) = _state.update { it.copy(fit = fit, zoom = 1f) }

    fun cycleFit() = setFit(PlayerFit.entries[(_state.value.fit.ordinal + 1) % PlayerFit.entries.size])

    fun setZoom(zoom: Float) = _state.update { it.copy(zoom = PlayerGestures.clampZoom(zoom)) }

    fun setLocked(locked: Boolean) = _state.update { it.copy(locked = locked) }

    /** "Try again" on the dead-end card: re-resolves and goes through every stream once more. */
    fun retry() {
        prefetched = null
        p2pAttempts = P2PAttempts()
        p2pDone = false
        open(episode, keepPositionMs = currentPositionForSwitch().takeIf { it > 0 })
    }

    fun onPipChanged(inPip: Boolean) {
        _state.update { it.copy(inPip = inPip) }
        saveProgress(force = true)
    }

    /** The activity left the screen (not into PiP). */
    fun onStop() {
        saveProgress(force = true)
    }

    // endregion

    // region Loading and failover

    private fun open(target: PlayerEpisode, keepPositionMs: Long?) {
        val sameEpisode = target.id == episode.id && _state.value.episode != null
        // Another episode (autoplay, Next) goes on as Play always did.
        if (_state.value.episode != null && !sameEpisode) onlySource = null
        if (!sameEpisode) {
            saveProgress(force = true)
            watchedFired = false
            historyFired = false
            playedThisEpisode = false
            upNextDismissed = false
            firedSkipStarts.clear()
            aniSkipSegments = emptyList()
            aniSkipFetchedFor = null
            lastSavedMs = -1L
            openSubtitlesJob?.cancel()
            openSubtitleOptions = emptyList()
            openSubtitlesFetchedFor = null
            subtitleCatJob?.cancel()
            subtitleCatOptions = emptyList()
            customOptions = emptyList()
            customDocuments.clear()
            prefetchStartedFor = null
            p2pAttempts = P2PAttempts()
            p2pDone = false
        }
        episode = target
        if (!sameEpisode) _state.update { it.copy(playRequested = true) }
        resolveJob?.cancel()
        fallbackJob?.cancel()
        upNextJob?.cancel()
        liveJob?.cancel()
        _state.update { it.copy(searching = emptyList()) }
        cancelLoadJobs()
        loadGeneration++
        readyThisLoad = false
        engine.stop()
        _position.value = PlayerPosition()
        _state.update {
            it.copy(
                episode = target,
                phase = PlayerPhase.RESOLVING,
                deadEnd = null,
                upNext = null,
                skipPill = null,
                skipSegments = if (sameEpisode) it.skipSegments else emptyList(),
                resumePrompt = if (sameEpisode) it.resumePrompt else null,
                openSubtitles = when {
                    session.imdbId == null -> OpenSubtitlesStatus.UNAVAILABLE
                    sameEpisode -> it.openSubtitles
                    else -> OpenSubtitlesStatus.IDLE
                },
                subtitleCat = if (sameEpisode) it.subtitleCat else SubtitleCatState(),
                positionMs = keepPositionMs ?: 0,
                durationMs = if (sameEpisode) it.durationMs else target.durationMs,
            )
        }
        val cached = prefetched?.takeIf {
            it.episodeId == target.id && it.kind == kind && keepPositionMs == null &&
                clock() - it.atMs < PREFETCH_TTL_MS
        }
        prefetched = null
        fallbackAsked = false
        ranked = emptyList()
        tried.clear()
        resolveJob = viewModelScope.launch {
            var fellBackTo: StreamKind? = null
            val streams = try {
                cached?.streams ?: withTimeout(RESOLVE_TIMEOUT_MS) {
                    resolveStreams(target).also { fellBackTo = it.second }.first
                }
            } catch (e: TimeoutCancellationException) {
                logcat(LogPriority.WARN, e) { "Player: resolving ${target.id} timed out" }
                return@launch askFallback(TIMED_OUT, keepPositionMs ?: resumeTarget(target))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                logcat(LogPriority.WARN, e) { "Player: resolving ${target.id} failed" }
                val reason = e.message ?: e::class.simpleName.orEmpty()
                return@launch askFallback(reason, keepPositionMs ?: resumeTarget(target))
            }
            ranked = sameSourceFirst(order(streams))
            tried.clear()
            _state.update {
                it.copy(streams = ranked, triedStreams = emptySet(), availableKinds = availableKinds(ranked))
            }
            if (session.live != null) {
                followLive(target, fellBackTo ?: kind)
            } else if (streams.isNotEmpty()) {
                addAnimeAddonStreams()
            }
            val start = keepPositionMs ?: resumeTarget(target)
            val first = (onlySource?.let(::fromSource) ?: ranked).firstOrNull(::mayStart)
                ?: return@launch askFallback(NO_STREAMS, start)
            val wanted = kind
            val playing = fellBackTo
                ?: SubDubChoice.fallbackKind(wanted, first).takeIf { session.kind == PlayerMediaKind.ANIME }
            if (wanted != null && playing != null) {
                toast(if (sameEpisode) PlayerToast.NoOtherKind else PlayerToast.KindFallback(wanted, playing))
            }
            playStream(first, start)
        }
    }

    /** Ranked for this title, then put in failover order: downloads, the remembered stream, dead mirrors last. */
    private fun order(streams: List<MediaStream>): List<MediaStream> {
        val ranked = StreamRanker.rank(
            streams,
            StreamPreferences(
                kind = kind,
                rememberedLabel = pickedLabel,
                quality = settings.defaultQuality,
                bingeGroup = bingeGroup,
                supportsMkv = engine.supportsMkv,
            ),
        ).filter { it.supported }.map { it.stream }
        // A started torrent is here because the user picked it in the source picker: it plays first. Listed torrents
        // (not started) come after every web stream; listed TorBox streams are web streams.
        val (picked, rest) = ranked.partition { it.torrent != null && !it.isOffer }
        val (offers, online) = rest.partition { it.isP2pOffer }
        return picked + StreamFailover.order(online, pickedLabel, kind) { mirrors.isDead(it.url) } + offers
    }

    /** After a stream played, its provider's streams of the same kind first, closest to it (downloads stay first). */
    private fun sameSourceFirst(list: List<MediaStream>): List<MediaStream> {
        val previous = lastPlayed ?: return list
        val (local, online) = list.partition { it.downloadId != null }
        return local + SameSourceRule.order(online, previous, session.torrentFreeSpace(), StreamGroups::provider)
    }

    /** A listed P2P torrent starts on its own only while its add-on isn't done and it fits in free space. */
    private fun mayStart(stream: MediaStream): Boolean =
        !stream.isP2pOffer || (!p2pDone && TorrentSpace.fits(stream, session.torrentFreeSpace()))

    private fun nextToStart(list: List<MediaStream>): MediaStream? = StreamFailover.next(list.filter(::mayStart), tried)

    /** Listed torrents after every other stream, also once more streams joined the list. */
    private fun torrentOffersLast(list: List<MediaStream>): List<MediaStream> {
        val (offers, others) = list.partition { it.isP2pOffer }
        return others + offers
    }

    /**
     * Starts a listed torrent (a P2P one after the one-time explanation, a TorBox one by fetching its link) and plays
     * it; a failure moves on like any stream's.
     */
    private fun startOffer(offer: MediaStream, startMs: Long) {
        cancelLoadJobs()
        _state.value.activeStream?.takeIf { it.url != offer.url }?.let(::closeStream)
        val generation = ++loadGeneration
        tried += offer.url
        readyThisLoad = false
        loadStartMs = startMs
        _state.update {
            it.copy(
                activeStream = offer,
                triedStreams = tried.toSet(),
                phase = PlayerPhase.LOADING,
                deadEnd = null,
            )
        }
        if (offer.torrent != null && !session.torrentWarningSeen()) {
            _state.update { it.copy(torrentConsent = offer) }
            return
        }
        if (offer.torrent != null) didStartTorrent(offer)
        val start = session.startOffer ?: return failover(TIMED_OUT)
        val target = episode
        offerJob?.cancel()
        offerJob = viewModelScope.launch {
            val started = try {
                start(target, offer)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                logcat(LogPriority.WARN, e) { "Player: ${offer.label} didn't start" }
                if (generation == loadGeneration) failover(e.message ?: TIMED_OUT)
                return@launch
            }
            if (generation != loadGeneration) {
                session.onStreamClosed(started)
                return@launch
            }
            playStream(started, startMs)
        }
    }

    /** The one-time explanation was accepted (the torrent starts) or cancelled (the next stream, if any). */
    fun answerTorrentConsent(accepted: Boolean) {
        val offer = _state.value.torrentConsent ?: return
        _state.update { it.copy(torrentConsent = null) }
        if (!accepted) return failover(TIMED_OUT, P2PFailure.BLOCKED)
        session.acceptTorrentWarning()
        startOffer(offer, loadStartMs)
    }

    private fun closeStream(stream: MediaStream?) {
        stream ?: return
        if (stream.torrent != null) {
            torrentJob?.cancel()
            _state.update { it.copy(torrent = null) }
        }
        session.onStreamClosed(stream)
    }

    private fun resumeTarget(target: PlayerEpisode): Long {
        if (settings.resumeBehaviour == ResumeBehaviour.START_OVER) return 0
        val position = WatchProgressPolicy.resumePosition(
            savedMs = target.positionMs,
            durationMs = target.durationMs,
            threshold = settings.watchedThreshold,
        )
        if (position > 0 && settings.resumeBehaviour == ResumeBehaviour.RESUME_WITH_PILL) {
            _state.update { it.copy(resumePrompt = ResumePrompt(position)) }
            resumePillJob?.cancel()
            resumePillJob = viewModelScope.launch {
                delay(RESUME_PILL_MS)
                _state.update { it.copy(resumePrompt = null) }
            }
        }
        return position
    }

    private fun playStream(stream: MediaStream, startMs: Long) {
        if (stream.isOffer) return startOffer(stream, startMs)
        cancelLoadJobs()
        _state.value.activeStream?.takeIf { it.url != stream.url }?.let(::closeStream)
        val generation = ++loadGeneration
        if (stream.torrent != null) {
            didStartTorrent(stream)
            torrentStartedAt = clock()
            torrentJob?.cancel()
            torrentJob = viewModelScope.launch { watchTorrent(stream, generation) }
        }
        readyThisLoad = false
        tracksSeenThisLoad = false
        audioAppliedThisLoad = false
        loadStartMs = startMs
        tried += stream.url
        pendingResumeMs = startMs.takeIf { it > 0 }
        lastGoodMs = startMs
        lastGoodAt = clock()
        bingeGroup = stream.bingeGroup
        _state.update {
            it.copy(
                activeStream = stream,
                kind = SubDubChoice.effectiveKind(stream)
                    .takeIf { kind -> kind != StreamKind.UNKNOWN && !SubDubChoice.isMultiAudio(stream) } ?: kind,
                triedStreams = tried.toSet(),
                phase = PlayerPhase.LOADING,
                qualities = emptyList(),
                selectedQuality = null,
                playingHeight = null,
                audioTracks = emptyList(),
                selectedAudio = null,
                deadEnd = null,
            )
        }
        engine.setSpeed(_state.value.rate)
        val number = episode.number.let { if (it == Math.floor(it)) it.toLong().toString() else it.toString() }
        engine.describe(
            session.title,
            listOfNotNull("E$number", episode.title).joinToString(" · "),
            episode.still ?: _state.value.artworkUrl,
        )
        engine.load(stream, startMs)
        // Paused while it was opening (or before a failover): the new stream stays paused with Play showing.
        if (!_state.value.playRequested) engine.pause()
        setupSubtitles(stream)
        updateSkipSegments(stream, engine.position().durationMs)
        // A torrent has its own patience (watchTorrent): it may be slow to start and still deliver.
        if (stream.torrent == null) {
            watchdogJob = viewModelScope.launch {
                delay(START_TIMEOUT_MS)
                if (generation == loadGeneration && !readyThisLoad) failover(TIMED_OUT)
            }
        }
        if (startMs > 0) {
            resumeJob = viewModelScope.launch { verifyResume(generation, startMs) }
        }
    }

    /**
     * Some hosts ignore the start position or drop a seek issued before the duration is known; keep re-seeking until
     * playback is near the target.
     */
    private suspend fun verifyResume(generation: Int, targetMs: Long) {
        repeat(RESUME_VERIFY_TRIES) {
            delay(RESUME_VERIFY_INTERVAL_MS)
            if (generation != loadGeneration || pendingResumeMs != targetMs) return
            val now = engine.position()
            if (abs(now.positionMs - targetMs) <= RESUME_TOLERANCE_MS) {
                pendingResumeMs = null
                return
            }
            if (now.durationMs > 0 && targetMs < now.durationMs) engine.seekTo(targetMs)
        }
        if (generation == loadGeneration) pendingResumeMs = null
    }

    /** [p2pFailure]: why a torrent failed, when [reason] doesn't say it. */
    private fun failover(reason: String, p2pFailure: P2PFailure? = null) {
        val resumeAt = if (readyThisLoad) engine.position().positionMs else loadStartMs
        val active = _state.value.activeStream
        active?.takeIf { it.downloadId == null && it.torrent == null }?.let { mirrors.failed(it.url) }
        if (active?.torrent != null && !p2pDone) {
            if (p2pRetry(active, p2pFailure ?: P2PFailure.classify(reason), resumeAt)) return
        }
        val next = nextToStart(onlySource?.let(::fromSource) ?: ranked)
            ?: return askFallback(reason, resumeAt)
        logcat(LogPriority.INFO) {
            "Player: ${_state.value.activeStream?.label} failed ($reason), trying ${next.label}"
        }
        toast(PlayerToast.TryingNext(next.label ?: next.quality ?: ""))
        playStream(next, resumeAt)
    }

    /** The key a torrent is counted by: its listed offer's URL, also once it started. */
    private fun torrentKey(stream: MediaStream): String =
        stream.torrent?.let { TorrentMagnet.identity(it.infoHash, it.fileIdx) } ?: stream.url

    private fun p2pProvider(stream: MediaStream): String? = StreamProvider.name(StreamGroups.provider(stream))

    private fun didStartTorrent(stream: MediaStream) {
        val provider = p2pProvider(stream) ?: return
        p2pAttempts = p2pAttempts.didStart(torrentKey(stream), provider)
    }

    /**
     * Rule 3 for a failed torrent ([P2PRetryRule]): the same one again from scratch once, then the add-on's next one
     * that fits. False when the add-on is done and failover goes on to other sources.
     */
    private fun p2pRetry(failed: MediaStream, failure: P2PFailure, resumeAt: Long): Boolean {
        val key = torrentKey(failed)
        val provider = p2pProvider(failed)
        val free = session.torrentFreeSpace()
        val offers = ranked.filter { it.isP2pOffer }
        val candidates = offers.map {
            P2PCandidate(it.url, p2pProvider(it), fits = TorrentSpace.fits(it, free), tried = it.url in tried)
        }
        val step = provider?.let { P2PRetryRule.step(key, it, failure, p2pAttempts, candidates) }
        when (step) {
            is P2PRetryStep.Retry -> {
                logcat(LogPriority.INFO) { "Player: ${failed.label} got no peers, retrying" }
                p2pAttempts = p2pAttempts.didRetry(key)
                closeStream(failed)
                toast(PlayerToast.P2PRetrying)
                val again = offers.firstOrNull { it.url == key } ?: failed.copy(url = key, headers = emptyMap())
                startOffer(again, resumeAt)
            }
            is P2PRetryStep.Next -> {
                logcat(LogPriority.INFO) { "Player: ${failed.label} failed ($failure), trying its next torrent" }
                toast(PlayerToast.P2PNext(provider))
                startOffer(offers.first { it.url == step.key }, resumeAt)
            }
            P2PRetryStep.FallBack, null -> {
                p2pDone = true
                return false
            }
        }
        return true
    }

    /**
     * Anime: the add-ons' streams (their torrents too) join the list while the source's stream starts, so Sources
     * offers them and failover reaches them. It is this load's one fallback lookup ([askFallback] waits for it).
     */
    private fun addAnimeAddonStreams() {
        if (session.kind != PlayerMediaKind.ANIME || fallbackAsked) return
        val fallback = session.fallback ?: return
        fallbackAsked = true
        val target = episode
        addonJob?.cancel()
        addonJob = viewModelScope.launch {
            val extra = try {
                withTimeout(RESOLVE_TIMEOUT_MS) { fallback(target) }
            } catch (_: TimeoutCancellationException) {
                emptyList()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                logcat(LogPriority.WARN, e) { "Player: add-on streams for ${target.id} failed" }
                emptyList()
            }
            if (target.id != episode.id || extra.isEmpty()) return@launch
            ranked = torrentOffersLast(StreamFailover.merge(ranked, order(extra)))
            _state.update { it.copy(streams = ranked, availableKinds = availableKinds(ranked)) }
        }
    }

    /**
     * The providers that hadn't answered when playback started: each one's streams join the list (and failover) when
     * it answers, and Sources lists who is still being asked.
     */
    private fun followLive(target: PlayerEpisode, asked: StreamKind?) {
        val live = session.live ?: return
        liveJob?.cancel()
        liveJob = viewModelScope.launch {
            live(target, asked).collect { sources ->
                if (target.id != episode.id) return@collect
                val known = ranked.mapTo(HashSet()) { it.url }
                val fresh = sources.streams.filter { it.url !in known }
                if (fresh.isNotEmpty()) ranked = torrentOffersLast(StreamFailover.merge(ranked, order(fresh)))
                _state.update {
                    it.copy(streams = ranked, searching = sources.pending, availableKinds = availableKinds(ranked))
                }
            }
            _state.update { it.copy(searching = emptyList()) }
        }
    }

    /** [source]'s streams in failover order: what "Continue with last source" may play (its P2P torrents last). */
    private fun fromSource(source: String): List<MediaStream> =
        ranked.filter { StreamProvider.name(StreamGroups.provider(it)) == StreamProvider.name(source) }

    /** Play from the last source found nothing that plays: no other source, Where to watch says why. */
    private fun leaveForSource(source: String) {
        cancelLoadJobs()
        engine.stop()
        closeStream(_state.value.activeStream)
        session.onSourceUnavailable(episode, source, tried.isEmpty())
        _sourceUnavailable.value = true
    }

    /** Every stream failed: once per load, asks the session for other add-ons or sources before dead-ending. */
    private fun askFallback(reason: String, resumeAt: Long) {
        onlySource?.let { return leaveForSource(it) }
        val fallback = session.fallback
        val pending = addonJob?.takeIf { it.isActive }
        if (pending != null) {
            // The add-ons were already asked: what they answer is the last thing to try.
            cancelLoadJobs()
            engine.stop()
            _state.update { it.copy(phase = PlayerPhase.RESOLVING) }
            fallbackJob?.cancel()
            fallbackJob = viewModelScope.launch {
                pending.join()
                val next = nextToStart(ranked) ?: return@launch fail(reason)
                toast(PlayerToast.TryingNext(next.label ?: next.quality ?: ""))
                playStream(next, resumeAt)
            }
            return
        }
        if (fallbackAsked || fallback == null) return fail(reason)
        fallbackAsked = true
        cancelLoadJobs()
        engine.stop()
        _state.update { it.copy(phase = PlayerPhase.RESOLVING) }
        val target = episode
        fallbackJob?.cancel()
        fallbackJob = viewModelScope.launch {
            val extra = try {
                withTimeout(RESOLVE_TIMEOUT_MS) { fallback(target) }
            } catch (_: TimeoutCancellationException) {
                emptyList()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                logcat(LogPriority.WARN, e) { "Player: fallback for ${target.id} failed" }
                emptyList()
            }
            if (target.id != episode.id) return@launch
            ranked = torrentOffersLast(StreamFailover.merge(ranked, order(extra)))
            _state.update { it.copy(streams = ranked) }
            val next = nextToStart(ranked) ?: return@launch fail(reason)
            toast(PlayerToast.TryingNext(next.label ?: next.quality ?: ""))
            playStream(next, resumeAt)
        }
    }

    private fun fail(reason: String) {
        cancelLoadJobs()
        engine.stop()
        closeStream(_state.value.activeStream)
        _state.update {
            it.copy(phase = PlayerPhase.FAILED, deadEnd = DeadEnd(reason, tried.size), triedStreams = tried.toSet())
        }
    }

    private fun cancelLoadJobs() {
        watchdogJob?.cancel()
        stallJob?.cancel()
        resumeJob?.cancel()
        subtitleJob?.cancel()
        cancelSubtitleSync()
    }

    /** A stream that buffers for [STALL_TIMEOUT_MS] mid-play has a dead mirror: move on from where it stopped. */
    private fun watchStall() {
        if (stallJob?.isActive == true || _state.value.activeStream?.torrent != null) return
        val generation = loadGeneration
        stallJob = viewModelScope.launch {
            delay(STALL_TIMEOUT_MS)
            val state = _state.value
            if (generation == loadGeneration && state.phase == PlayerPhase.BUFFERING && state.playRequested) {
                failover(STALLED)
            }
        }
    }

    /**
     * Feeds the P2P chip and gives the torrent up only when it failed or sent nothing while the player waited
     * ([TorrentPatience]); a torrent paused because the VPN dropped just waits for it.
     */
    private suspend fun watchTorrent(stream: MediaStream, generation: Int) {
        val patience = TorrentPatience(clock)
        session.torrentStatus(stream).collect { status ->
            _state.update { it.copy(torrent = status) }
            val state = _state.value
            val waiting = state.phase == PlayerPhase.LOADING ||
                (state.phase == PlayerPhase.BUFFERING && state.playRequested)
            if (generation == loadGeneration && patience.giveUp(status, waiting, readyThisLoad)) {
                val failure = when {
                    status?.error != null -> P2PFailure.classify(status.error)
                    !readyThisLoad && (status == null || status.length == 0L || status.peers == 0) ->
                        P2PFailure.NO_PEERS
                    else -> P2PFailure.OTHER
                }
                failover(status?.error ?: if (readyThisLoad) STALLED else TIMED_OUT, failure)
            }
        }
    }

    private fun reloadTorrent(stream: MediaStream) {
        val generation = loadGeneration
        watchdogJob?.cancel()
        watchdogJob = viewModelScope.launch {
            delay(TORRENT_RELOAD_MS)
            if (generation == loadGeneration && !readyThisLoad) engine.load(stream, loadStartMs)
        }
    }

    private fun currentPositionForSwitch(): Long =
        pendingResumeMs ?: engine.position().positionMs.takeIf { readyThisLoad } ?: _state.value.positionMs

    // endregion

    // region Engine events

    private fun onEngineEvent(event: EngineEvent) {
        when (event) {
            EngineEvent.Ready -> {
                readyThisLoad = true
                playedThisEpisode = true
                onlySource = null
                watchdogJob?.cancel()
                _state.value.activeStream?.let { mirrors.played(it.url) }
                _state.value.activeStream?.takeIf { it.downloadId == null }
                    ?.let { StreamTrait.of(it, StreamGroups.provider(it)) }
                    ?.let { lastPlayed = it }
                _state.update {
                    it.copy(phase = if (engine.isPlaying()) PlayerPhase.PLAYING else PlayerPhase.PAUSED)
                }
                _state.value.activeStream?.let { session.onStreamChosen(episode, it) }
                if (engine.isPlaying()) reportPlayback(PlaybackEvent.PLAY)
                if (!historyFired && !session.incognito) {
                    historyFired = true
                    val target = episode
                    viewModelScope.launch { session.onHistory(target) }
                }
            }
            is EngineEvent.Buffering -> {
                if (!readyThisLoad) return
                val phase = _state.value.phase
                if (event.buffering && phase != PlayerPhase.ENDED && _state.value.playRequested) {
                    _state.update { it.copy(phase = PlayerPhase.BUFFERING) }
                    watchStall()
                } else if (!event.buffering) {
                    stallJob?.cancel()
                }
                if (!event.buffering && phase == PlayerPhase.BUFFERING) {
                    _state.update {
                        it.copy(phase = if (engine.isPlaying()) PlayerPhase.PLAYING else PlayerPhase.PAUSED)
                    }
                }
            }
            is EngineEvent.PlayingChanged -> {
                if (!readyThisLoad) return
                val phase = _state.value.phase
                if (event.playing) {
                    _state.update { it.copy(phase = PlayerPhase.PLAYING, playRequested = true) }
                    reportPlayback(PlaybackEvent.PLAY)
                } else if (phase == PlayerPhase.PLAYING) {
                    _state.update { it.copy(phase = PlayerPhase.PAUSED) }
                    saveProgress(force = true)
                    reportPlayback(PlaybackEvent.PAUSE)
                }
            }
            EngineEvent.Ended -> onEnded()
            is EngineEvent.Error -> {
                logcat(LogPriority.WARN) { "Player: engine error ${event.message}" }
                val active = _state.value.activeStream
                // A torrent that hasn't played keeps its start deadline: the player asks its engine again.
                if (active?.torrent != null && !readyThisLoad &&
                    clock() - torrentStartedAt < P2PStartRule.deadlineMs(isP2p = true, webMs = START_TIMEOUT_MS)
                ) {
                    return reloadTorrent(active)
                }
                failover(event.message)
            }
            is EngineEvent.Tracks -> onTracks(event)
            is EngineEvent.VideoSize -> _state.update {
                it.copy(videoWidth = event.width, videoHeight = event.height, playingHeight = event.height)
            }
            is EngineEvent.Cues -> if (embeddedActive) {
                embeddedCues.onCues(event.atMs, event.cues)
                refreshCues(engine.position().positionMs)
            }
        }
    }

    private fun onTracks(event: EngineEvent.Tracks) {
        _state.update {
            it.copy(qualities = event.qualities, audioTracks = event.audio, selectedAudio = event.selectedAudio)
        }
        if (!audioAppliedThisLoad && event.audio.size > 1) {
            audioAppliedThisLoad = true
            // An anime stream with the original audio and a dub starts on the track of the title's Sub / Dub choice
            // (a language the viewer picked for the title still wins).
            val byKind = audioOffersBoth() && rememberedAudio.isNullOrBlank()
            val pick = if (byKind) {
                SubDubChoice.audioTrack(audioCandidates(), kind, dubLanguages())
            } else {
                TrackSelection.pickAudio(
                    event.audio.map { it.id to TrackSelection.Candidate(it.label, it.language) },
                    rememberedAudio,
                    settings.preferredAudio,
                )
            }
            if (pick != null && pick != event.selectedAudio) {
                engine.selectAudio(pick)
                _state.update { it.copy(selectedAudio = pick) }
            }
            if (audioOffersBoth()) {
                _state.update { it.copy(kind = currentKind(), availableKinds = availableKinds(ranked)) }
                if (!userPickedSubtitle) autoPickSubtitle()
            }
        }
        val embedded = event.text.map {
            SubtitleOption(
                SubtitleRef("embedded:${it.id}", it.label, it.language),
                it.label,
                SubtitleOrigin.EMBEDDED,
                it.id,
            )
        }
        if (embedded != embeddedOptions) {
            embeddedOptions = embedded
            setOptions()
            if (!userPickedSubtitle) autoPickSubtitle()
        }
        if (!tracksSeenThisLoad && event.qualities.isNotEmpty()) {
            tracksSeenThisLoad = true
            val preferred = settings.defaultQuality ?: return
            val closest = event.qualities.mapNotNull { it.height }
                .minWithOrNull(compareBy<Int> { abs(it - preferred) }.thenByDescending { it })
            if (closest != null) selectQuality(closest)
        }
    }

    private fun onEnded() {
        val duration = engine.position().durationMs
        _state.update { it.copy(phase = PlayerPhase.ENDED, positionMs = duration) }
        checkWatched(duration, duration)
        saveProgress(force = true)
        if (sleepTimer?.endOfEpisode == true) {
            setSleep(null)
            toast(PlayerToast.SleepStopped)
            _state.update { it.copy(upNext = null) }
            return
        }
        val next = nextEpisode(skipFiller = settings.skipFiller)
        if (next == null || !settings.autoplay || upNextDismissed) {
            _state.update { it.copy(upNext = null) }
            return
        }
        upNextJob?.cancel()
        upNextJob = viewModelScope.launch {
            for (left in UP_NEXT_COUNTDOWN downTo 1) {
                _state.update { it.copy(upNext = UpNext(next, countdown = left)) }
                delay(1_000)
            }
            playEpisode(next)
        }
    }

    // endregion

    // region Tick

    private fun tick() {
        val now = engine.position()
        _position.value = now
        refreshCues(now.positionMs)
        sleepTimer?.let {
            if (it.expired(clock())) {
                setSleep(null)
                engine.pause()
                toast(PlayerToast.SleepStopped)
            }
        }
        if (!readyThisLoad) return
        val position = now.positionMs
        val duration = now.durationMs

        pendingResumeMs?.let { if (abs(position - it) <= RESUME_TOLERANCE_MS) pendingResumeMs = null }

        if (duration > 0) maybeFetchAniSkip(duration)

        val segments = _state.value.skipSegments
        val resumePending = pendingResumeMs != null
        SkipLogic.autoSkipAt(position, segments, settings.skipToggles, firedSkipStarts, resumePending)?.let {
            firedSkipStarts += it.startMs
            engine.seekTo(it.endMs)
            userSeeked = true
            toast(PlayerToast.Skipped(it.type, it), UNDO_TOAST_MS)
        }
        val pillSegments = segments.filter { settings.skipModes.mode(it.type) != SkipMode.OFF }
        val pill = SkipLogic.pillSegment(position, pillSegments, settings.skipToggles, firedSkipStarts, resumePending)

        checkWatched(position, duration)
        maybePrefetch(position, duration)
        val upNext = upNextPill(position, duration)

        val clockNow = clock()
        val current = _state.value
        val publish = clockNow - lastPublishAt >= PUBLISH_MS
        if (publish || pill != current.skipPill || (current.upNext?.countdown == null && upNext != current.upNext)) {
            if (publish) lastPublishAt = clockNow
            _state.update {
                it.copy(
                    positionMs = if (publish) position else it.positionMs,
                    sleepRemainingMs = sleepTimer?.remainingMs(clockNow),
                    durationMs = if (duration > 0) duration else it.durationMs,
                    skipPill = pill,
                    upNext = if (it.upNext?.countdown != null) it.upNext else upNext,
                )
            }
        }

        if (engine.isPlaying() && clockNow - lastSaveAt >= PROGRESS_INTERVAL_MS) saveProgress(force = false)
    }

    private fun upNextPill(position: Long, duration: Long): UpNext? {
        if (_state.value.single || upNextDismissed || duration <= 0 || duration - position > UP_NEXT_PILL_MS) {
            return null
        }
        return nextEpisode(skipFiller = settings.skipFiller)?.let { UpNext(it) }
    }

    private fun checkWatched(position: Long, duration: Long) {
        if (watchedFired || session.incognito) return
        val endingStart = _state.value.skipSegments.firstOrNull { SkipLogic.isEnding(it.type) }?.startMs
        if (!WatchProgressPolicy.isWatched(position, duration, endingStart, settings.watchedThreshold)) return
        watchedFired = true
        saveProgress(force = true)
        val target = episode
        updateEpisode(target.id) { it.copy(seen = true) }
        viewModelScope.launch { session.onWatched(target) }
    }

    private fun maybePrefetch(position: Long, duration: Long) {
        if (!shouldPrefetch(position, duration)) return
        val next = nextEpisode(skipFiller = settings.skipFiller) ?: return
        if (prefetchStartedFor == next.id) return
        prefetchStartedFor = next.id
        val prefetchKind = kind
        prefetchJob = viewModelScope.launch {
            try {
                prefetched = Prefetch(next.id, prefetchKind, resolveStreams(next).first, clock())
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                logcat(LogPriority.INFO, e) { "Player: prefetching ${next.id} failed" }
            }
        }
    }

    private fun refreshCues(positionMs: Long) {
        val state = _state.value
        _cues.value = if (embeddedActive) {
            embeddedCues.active(positionMs, state.subtitleDelayMs)
        } else {
            cueIndex?.active(positionMs, state.subtitleDelayMs, state.subtitleSkew).orEmpty()
        }
    }

    // endregion

    // region Progress

    private fun saveProgress(force: Boolean) {
        if (session.incognito || !readyThisLoad || pendingResumeMs != null) return
        val now = engine.position()
        if (now.durationMs <= 0 && now.positionMs <= 0) return
        val clockNow = clock()
        if (!force && clockNow - lastSaveAt < PROGRESS_INTERVAL_MS) return
        if (now.positionMs == lastSavedMs) return
        val elapsed = clockNow - lastGoodAt
        if (!WatchProgressPolicy.shouldPersist(now.positionMs, lastGoodMs, elapsed, now.durationMs, userSeeked)) {
            return
        }
        userSeeked = false
        lastGoodMs = now.positionMs
        lastGoodAt = clockNow
        lastSavedMs = now.positionMs
        lastSaveAt = clockNow
        val target = episode
        updateEpisode(target.id) { it.copy(positionMs = now.positionMs, durationMs = now.durationMs) }
        viewModelScope.launch { session.onProgress(target, now.positionMs, now.durationMs) }
    }

    private fun updateEpisode(id: String, transform: (PlayerEpisode) -> PlayerEpisode) {
        _state.update { state ->
            state.copy(
                episodes = state.episodes.map { if (it.id == id) transform(it) else it },
                episode = state.episode?.let { if (it.id == id) transform(it) else it },
            )
        }
        if (episode.id == id) episode = transform(episode)
    }

    // endregion

    // region Subtitles and skips

    private fun setupSubtitles(stream: MediaStream) {
        sourceOptions = stream.subtitles.map { ref ->
            SubtitleOption(ref, ref.label.ifBlank { MediaLanguage.displayName(ref.lang) })
        }
        embeddedOptions = emptyList()
        userPickedSubtitle = false
        val options = allOptions()
        _state.update { it.copy(subtitles = options, selectedSubtitle = -1) }
        loadSubtitle(initialSubtitle(options, stream))
        maybeAutoOpenSubtitles(stream)
    }

    private fun candidate(option: SubtitleOption) = TrackSelection.Candidate(option.label, option.ref.lang)

    /** The kind [stream] plays as: its own, else (multi-audio or untagged) the selected track's or the choice. */
    private fun playingKind(stream: MediaStream): StreamKind? {
        if (stream.url == _state.value.activeStream?.url) return currentKind()
        val effective = SubDubChoice.effectiveKind(stream)
        return if (effective == StreamKind.UNKNOWN || SubDubChoice.isMultiAudio(stream)) kind else effective
    }

    /** The session's earlier pick (same label), else memory and preferred languages. */
    private fun initialSubtitle(options: List<SubtitleOption>, stream: MediaStream): Int {
        if (options.isEmpty() || subtitlesOff) return -1
        subtitleChoice?.let { label ->
            val index = options.indexOfFirst { it.label == label }
            if (index >= 0) return index
        }
        return TrackSelection.pickSubtitle(
            options.map(::candidate),
            rememberedSubtitle,
            settings.preferredSubtitleLanguages,
            dub = playingKind(stream) == StreamKind.DUB,
        ).index
    }

    /** Re-picks after embedded tracks or OpenSubtitles results arrive, unless the user chose this load. */
    private fun autoPickSubtitle() {
        val stream = _state.value.activeStream ?: return
        val options = _state.value.subtitles
        val index = initialSubtitle(options, stream)
        if (options.getOrNull(index) != options.getOrNull(_state.value.selectedSubtitle)) loadSubtitle(index)
    }

    /**
     * The panel's list: the stream's tracks, then online results in the "Subtitle languages" (unless all are on),
     * then the viewer's files. The selected track always stays listed.
     */
    private fun allOptions(): List<SubtitleOption> {
        val state = _state.value
        val selected = state.subtitles.getOrNull(state.selectedSubtitle)
        val online = openSubtitleOptions + subtitleCatOptions
        val languages = settings.preferredSubtitleLanguages
        val shown = online.filter {
            it == selected || OnlineSubtitleFilter.keep(it.ref.lang, languages, state.allSubtitleLanguages)
        }
        _state.update { it.copy(hiddenOnlineSubtitles = online.size - shown.size) }
        return sourceOptions + embeddedOptions + shown + customOptions
    }

    /** Rebuilds the list, keeping the selected track selected. */
    private fun setOptions() {
        val options = allOptions()
        _state.update { state ->
            val current = state.subtitles.getOrNull(state.selectedSubtitle)
            state.copy(subtitles = options, selectedSubtitle = current?.let { options.indexOf(it) } ?: -1)
        }
    }

    /** No track in a preferred language: ask OpenSubtitles once per episode. */
    private fun maybeAutoOpenSubtitles(stream: MediaStream) {
        if (session.imdbId == null || playingKind(stream) == StreamKind.DUB || subtitlesOff) return
        if (rememberedSubtitle == TrackSelection.OFF || openSubtitlesFetchedFor == episode.id) return
        val preferred = settings.preferredSubtitleLanguages
        if (preferred.isEmpty()) return
        if (TrackSelection.preferredIndex(sourceOptions.map(::candidate), preferred) >= 0) return
        fetchOpenSubtitles(auto = true)
    }

    private fun fetchOpenSubtitles(auto: Boolean) {
        val imdbId = session.imdbId ?: return
        if (openSubtitlesFetchedFor == episode.id && _state.value.openSubtitles != OpenSubtitlesStatus.EMPTY) return
        val target = episode
        val number = target.number
        val movie = session.kind == PlayerMediaKind.MOVIE
        if (!movie && (number <= 0 || number != Math.floor(number))) {
            _state.update { it.copy(openSubtitles = OpenSubtitlesStatus.EMPTY) }
            return
        }
        openSubtitlesFetchedFor = target.id
        _state.update { it.copy(openSubtitles = OpenSubtitlesStatus.LOADING) }
        openSubtitlesJob?.cancel()
        val file = _state.value.activeStream?.file
        openSubtitlesJob = viewModelScope.launch {
            val refs = try {
                if (movie) {
                    openSubtitles(imdbId, null, null, file)
                } else {
                    openSubtitles(imdbId, target.season ?: 1, number.toInt(), file)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                logcat(LogPriority.WARN, e) { "Player: OpenSubtitles failed" }
                emptyList()
            }
            if (target.id != episode.id) return@launch
            openSubtitleOptions = refs.map { SubtitleOption(it, it.label, SubtitleOrigin.OPENSUBTITLES) }
            setOptions()
            _state.update {
                it.copy(openSubtitles = if (refs.isEmpty()) OpenSubtitlesStatus.EMPTY else OpenSubtitlesStatus.LOADED)
            }
            if (auto && !userPickedSubtitle) autoPickSubtitle()
        }
    }

    private fun loadSubtitle(index: Int) {
        subtitleJob?.cancel()
        cancelSubtitleSync()
        val option = _state.value.subtitles.getOrNull(index)
        val wasEmbedded = embeddedActive
        embeddedActive = option?.embeddedId != null
        if (option?.embeddedId != null) {
            cueIndex = null
            embeddedCues.clear()
            engine.selectText(option.embeddedId)
            _state.update { it.copy(selectedSubtitle = index, subtitleLoading = false) }
            refreshCues(engine.position().positionMs)
            return
        }
        if (wasEmbedded) engine.selectText(null)
        if (option == null) {
            cueIndex = null
            _cues.value = emptyList()
            _state.update { it.copy(selectedSubtitle = -1, subtitleLoading = false) }
            return
        }
        customDocuments[option.ref.url]?.let { document ->
            cueIndex = CueIndex(document.cues)
            _state.update { it.copy(selectedSubtitle = index, subtitleLoading = false) }
            refreshCues(engine.position().positionMs)
            return
        }
        // OpenSubtitles files are not on the stream's host, so they don't get its headers.
        val headers = if (option.origin ==
            SubtitleOrigin.SOURCE
        ) {
            _state.value.activeStream?.headers.orEmpty()
        } else {
            emptyMap()
        }
        _state.update { it.copy(selectedSubtitle = index, subtitleLoading = true) }
        subtitleJob = viewModelScope.launch {
            try {
                val document = SubtitleParser.parse(subtitleFetcher.fetch(option.ref, headers))
                cueIndex = CueIndex(document.cues)
                refreshCues(engine.position().positionMs)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                logcat(LogPriority.WARN, e) { "Player: subtitle ${option.ref.url} failed" }
                cueIndex = null
                _cues.value = emptyList()
                toast(PlayerToast.SubtitleFailed)
            }
            _state.update { it.copy(subtitleLoading = false) }
        }
    }

    private fun maybeFetchAniSkip(durationMs: Long) {
        val malId = session.malId ?: return
        if (aniSkipFetchedFor == episode.id) return
        aniSkipFetchedFor = episode.id
        val number = episode.number
        if (number <= 0 || number != Math.floor(number)) return
        val target = episode
        viewModelScope.launch {
            val segments = try {
                skipTimes(malId, number.toInt(), durationMs)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                emptyList()
            }
            if (target.id != episode.id) return@launch
            aniSkipSegments = segments
            _state.value.activeStream?.let { updateSkipSegments(it, durationMs) }
        }
    }

    /** The source's own segments win; AniSkip fills in types the source didn't report. */
    private fun updateSkipSegments(stream: MediaStream, durationMs: Long) {
        val own = stream.skips
        val ownCategories = own.map { skipCategory(it.type) }.toSet()
        val extra = aniSkipSegments.filter { skipCategory(it.type) !in ownCategories }
        _state.update { it.copy(skipSegments = SkipLogic.sanitize(own + extra, durationMs)) }
    }

    private fun skipCategory(type: SkipType): Int = when {
        type == SkipType.RECAP -> 2
        SkipLogic.isEnding(type) -> 1
        else -> 0
    }

    // endregion

    private fun orderedEpisodes(): List<PlayerEpisode> =
        NextEpisodeRule.ordered(episode.id, _state.value.episodes, ::candidate)

    private fun candidate(episode: PlayerEpisode) =
        EpisodeCandidate(episode.id, episode.number, filler = episode.filler, season = episode.season)

    private fun nextEpisode(skipFiller: Boolean): PlayerEpisode? {
        val episodes = _state.value.episodes
        val next = NextEpisodeRule.next(
            episode.id,
            episodes.map(::candidate),
            skipFiller,
        ) ?: return null
        return episodes.firstOrNull { it.id == next.id }
    }

    private fun toast(toast: PlayerToast, durationMs: Long = TOAST_MS) {
        toastJob?.cancel()
        _state.update { it.copy(toast = toast) }
        toastJob = viewModelScope.launch {
            delay(durationMs)
            _state.update { it.copy(toast = null) }
        }
    }

    private fun reportPlayback(event: PlaybackEvent) {
        if (session.incognito || !readyThisLoad) return
        val now = engine.position()
        session.onPlayback(episode, event, now.positionMs, now.durationMs)
    }

    /** Saves progress and stops all work. Called when the view model is cleared; tests call it directly. */
    fun release() {
        saveProgress(force = true)
        reportPlayback(PlaybackEvent.CLOSE)
        tickJob.cancel()
        resolveJob?.cancel()
        upNextJob?.cancel()
        openSubtitlesJob?.cancel()
        prefetchJob?.cancel()
        cancelLoadJobs()
        closeStream(_state.value.activeStream)
        session.onClose()
        engine.listener = null
    }

    override fun onCleared() {
        release()
        engine.release()
    }

    class Factory(
        private val create: () -> PlayerViewModel,
    ) : ViewModelProvider.Factory {
        @Suppress("UNCHECKED_CAST")
        override fun <T : ViewModel> create(modelClass: Class<T>): T = create() as T
    }

    companion object {
        const val TICK_MS = 250L
        private const val MAX_SUBTITLECAT_RELEASES = 12
        const val PUBLISH_MS = 1_000L
        const val PROGRESS_INTERVAL_MS = 10_000L

        /** A stream that isn't ready by then is treated as dead and the next one is tried. */
        const val START_TIMEOUT_MS = 20_000L
        const val STALL_TIMEOUT_MS = 20_000L

        /** A torrent the player failed to read before its deadline is loaded again after this. */
        const val TORRENT_RELOAD_MS = 3_000L
        const val RESOLVE_TIMEOUT_MS = 45_000L
        const val RESUME_VERIFY_TRIES = 16
        const val RESUME_VERIFY_INTERVAL_MS = 750L
        const val RESUME_TOLERANCE_MS = 8_000L
        const val RESUME_PILL_MS = 6_000L
        const val UP_NEXT_PILL_MS = 75_000L
        const val UP_NEXT_COUNTDOWN = 5
        const val TOAST_MS = 2_500L
        const val UNDO_TOAST_MS = 5_000L

        /** Share of the episode after which the next episode's streams are fetched. */
        const val PREFETCH_AT = 0.85

        /** Stream URLs often expire; prefetched ones older than this are fetched again. */
        const val PREFETCH_TTL_MS = 10 * 60_000L

        fun shouldPrefetch(positionMs: Long, durationMs: Long): Boolean =
            durationMs > 0 && positionMs >= durationMs * PREFETCH_AT

        const val NO_STREAMS = "No streams"
        const val TIMED_OUT = "Timed out"
        const val STALLED = "Stalled"
    }
}
