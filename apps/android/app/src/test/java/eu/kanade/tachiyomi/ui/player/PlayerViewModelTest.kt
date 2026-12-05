package eu.kanade.tachiyomi.ui.player

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.setMain
import mihon.feature.media.core.DebridRef
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.MirrorHealth
import mihon.feature.media.core.P2PStartRule
import mihon.feature.media.core.SkipMode
import mihon.feature.media.core.SkipModes
import mihon.feature.media.core.SkipSegment
import mihon.feature.media.core.SkipType
import mihon.feature.media.core.StreamKind
import mihon.feature.media.core.SubtitleRef
import mihon.feature.media.core.TorrentRef
import mihon.feature.media.torrent.TorrentStatus
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test

@OptIn(ExperimentalCoroutinesApi::class)
class PlayerViewModelTest {

    private val dispatcher = StandardTestDispatcher()
    private val scope = TestScope(dispatcher)
    private lateinit var engine: FakeEngine
    private val viewModels = mutableListOf<PlayerViewModel>()

    private val episodes = listOf(
        PlayerEpisode("e1", 1.0, durationMs = MINUTES_24),
        PlayerEpisode("e2", 2.0, durationMs = MINUTES_24),
        PlayerEpisode("e3", 3.0, durationMs = MINUTES_24),
    )

    @BeforeEach
    fun setUp() {
        Dispatchers.setMain(dispatcher)
        engine = FakeEngine()
    }

    @AfterEach
    fun tearDown() {
        viewModels.forEach { it.release() }
        Dispatchers.resetMain()
    }

    private fun stream(label: String, kind: StreamKind = StreamKind.SUB, quality: String = "1080p") =
        MediaStream(url = "https://cdn.example/$label/${kind.raw}.m3u8", quality = quality, label = label, kind = kind)

    private fun viewModel(
        episodes: List<PlayerEpisode> = this.episodes,
        kind: PlayerMediaKind = PlayerMediaKind.ANIME,
        start: String = "e1",
        settings: PlayerSettings = PlayerSettings(),
        resolve: suspend (PlayerEpisode) -> List<MediaStream> = { listOf(stream("A"), stream("B")) },
        onProgress: (PlayerEpisode, Long, Long) -> Unit = { _, _, _ -> },
        onWatched: (PlayerEpisode) -> Unit = {},
        skips: List<SkipSegment> = emptyList(),
        malId: Int? = null,
        imdbId: String? = null,
        rememberedSubtitle: String? = null,
        onSubtitleChosen: (String) -> Unit = {},
        openSubtitles: List<SubtitleRef> = emptyList(),
        subtitleFile: ByteArray = ByteArray(0),
        fallback: (suspend (PlayerEpisode) -> List<MediaStream>)? = null,
        mirrors: MirrorHealth = MirrorHealth(),
        rememberedLabel: String? = null,
        preferredKind: StreamKind? = null,
        resolveKind: (suspend (PlayerEpisode, StreamKind?) -> List<MediaStream>)? = null,
        offersSubAndDub: Boolean = false,
        onKindChosen: (StreamKind) -> Unit = {},
        onStreamClosed: (MediaStream) -> Unit = {},
        torrentStatus: (MediaStream) -> Flow<TorrentStatus?> = { flowOf(null) },
        startOffer: (suspend (PlayerEpisode, MediaStream) -> MediaStream)? = null,
        torrentWarningSeen: () -> Boolean = { true },
        onlySource: String? = null,
        onSourceUnavailable: (PlayerEpisode, String, Boolean) -> Unit = { _, _, _ -> },
    ): PlayerViewModel {
        val session = PlaybackSession(
            mediaId = "m",
            title = "Show",
            kind = kind,
            episodes = episodes,
            startEpisodeId = start,
            resolve = resolve,
            onProgress = { e, p, d -> onProgress(e, p, d) },
            onWatched = { onWatched(it) },
            onSubtitleChosen = onSubtitleChosen,
            malId = malId,
            imdbId = imdbId,
            rememberedSubtitle = rememberedSubtitle,
            fallback = fallback,
            rememberedLabel = rememberedLabel,
            preferredKind = preferredKind,
            resolveKind = resolveKind,
            offersSubAndDub = offersSubAndDub,
            onKindChosen = onKindChosen,
            onStreamClosed = onStreamClosed,
            torrentStatus = torrentStatus,
            startOffer = startOffer,
            torrentWarningSeen = torrentWarningSeen,
            onlySource = onlySource,
            onSourceUnavailable = onSourceUnavailable,
        )
        return PlayerViewModel(
            session = session,
            engine = engine,
            settings = settings,
            subtitleFetcher = { _, _ -> subtitleFile },
            skipTimes = { _, _, _ -> skips },
            openSubtitles = { _, _, _, _ -> openSubtitles },
            clock = { dispatcher.scheduler.currentTime },
            mirrors = mirrors,
        ).also { viewModels += it }
    }

    private fun advance(ms: Long) {
        dispatcher.scheduler.advanceTimeBy(ms)
        dispatcher.scheduler.runCurrent()
    }

    @Test
    fun `fails over in rank order then dead-ends`() {
        val vm = viewModel(resolve = { listOf(stream("A"), stream("B"), stream("C")) })
        scope.runCurrent()
        assertEquals("A", engine.loaded.last().first.label)

        engine.emit(EngineEvent.Error("HTTP 403"))
        assertEquals("B", engine.loaded.last().first.label)

        // B never becomes ready: the watchdog moves on.
        advance(PlayerViewModel.START_TIMEOUT_MS + 1)
        assertEquals("C", engine.loaded.last().first.label)

        engine.emit(EngineEvent.Error("HTTP 404"))
        val state = vm.state.value
        assertEquals(PlayerPhase.FAILED, state.phase)
        assertEquals(3, state.deadEnd?.triedCount)
        assertEquals(listOf("A", "B", "C"), engine.loaded.map { it.first.label })
    }

    @Test
    fun `play from the last source never switches to another source`() {
        val left = mutableListOf<Pair<String, Boolean>>()
        val vm = viewModel(
            resolve = { listOf(stream("A"), stream("B", quality = "720p"), stream("B", StreamKind.DUB)) },
            onlySource = "B",
            onSourceUnavailable = { _, source, missing -> left += source to missing },
        )
        scope.runCurrent()
        assertEquals("B", engine.loaded.last().first.label)
        engine.emit(EngineEvent.Error("HTTP 403"))
        assertEquals("B", engine.loaded.last().first.label)
        engine.emit(EngineEvent.Error("HTTP 403"))
        assertEquals(listOf("B", "B"), engine.loaded.map { it.first.label })
        assertEquals(listOf("B" to false), left)
        assertEquals(true, vm.sourceUnavailable.value)
    }

    @Test
    fun `play from the last source leaves when it lacks the episode`() {
        val left = mutableListOf<Pair<String, Boolean>>()
        val vm = viewModel(onlySource = "Z", onSourceUnavailable = { _, source, missing -> left += source to missing })
        scope.runCurrent()
        assertEquals(emptyList<String?>(), engine.loaded.map { it.first.label })
        assertEquals(listOf("Z" to true), left)
        assertEquals(true, vm.sourceUnavailable.value)
    }

    @Test
    fun `a torrent with no peers starts again once, then the add-on's next torrents, at most 3`() {
        fun offer(hash: String) = MediaStream(
            url = "magnet:?xt=urn:btih:$hash",
            quality = "1080p",
            label = "Seeder",
            torrent = TorrentRef(hash),
        )
        val noPeers = TorrentStatus(TorrentStatus.Phase.FAILED, 0, 0, 0, 0, 0, 0, 0, error = "No peers found")
        val started = mutableListOf<String>()
        viewModel(
            resolve = { listOf(stream("Web"), offer("a"), offer("b"), offer("c"), offer("d")) },
            startOffer = { _, s ->
                started += s.torrent!!.infoHash
                s.copy(url = "http://127.0.0.1:4000/t/${s.torrent!!.infoHash}/v.mkv")
            },
            torrentStatus = { flowOf(noPeers) },
        )
        scope.runCurrent()
        engine.emit(EngineEvent.Error("HTTP 503"))
        scope.runCurrent()
        assertEquals(listOf("a", "a", "b", "c"), started)
    }

    @Test
    fun `a picked torrent plays first, shows its status and is closed when the player moves on`() {
        val torrent = MediaStream(
            url = "http://127.0.0.1:4000/t/token/Sintel.mkv",
            quality = "1080p",
            label = "Add-on",
            torrent = TorrentRef("08ada5a7a6183aae1e09d831df6748d566095a10"),
        )
        val status = TorrentStatus(TorrentStatus.Phase.STREAMING, 4, 2, 1000, 0, 50, 100, 0)
        val closed = mutableListOf<MediaStream>()
        val vm = viewModel(
            resolve = { listOf(stream("A"), torrent, stream("B")) },
            onStreamClosed = { closed += it },
            torrentStatus = { flowOf(status) },
        )
        scope.runCurrent()
        assertEquals(torrent, engine.loaded.last().first)
        assertEquals(status, vm.state.value.torrent)
        assertTrue(closed.isEmpty())

        // Before its start deadline a player error loads it again.
        engine.emit(EngineEvent.Error("HTTP 503"))
        scope.runCurrent()
        val loads = engine.loaded.size
        advance(PlayerViewModel.TORRENT_RELOAD_MS)
        assertEquals(loads + 1, engine.loaded.size)
        assertEquals(torrent, engine.loaded.last().first)
        assertTrue(closed.isEmpty())

        // It failed after the deadline: the web streams follow in rank order, and the torrent is let go.
        advance(P2PStartRule.TORRENT_START_MS)
        engine.emit(EngineEvent.Error("HTTP 503"))
        scope.runCurrent()
        assertEquals("A", engine.loaded.last().first.label)
        assertEquals(listOf(torrent), closed)
        assertNull(vm.state.value.torrent)

        vm.release()
        assertEquals("A", closed.last().label)
    }

    @Test
    fun `a TorBox stream plays before P2P torrents, without the torrent explanation`() {
        val ref = TorrentRef("a1b2c3d4e5f60718293a4b5c6d7e8f9012345678", 1)
        val p2p = MediaStream(
            url = "magnet:?xt=urn:btih:08ada5a7a6183aae1e09d831df6748d566095a10",
            quality = "2160p",
            label = "Add-on",
            torrent = TorrentRef("08ada5a7a6183aae1e09d831df6748d566095a10"),
        )
        val torBox = MediaStream(
            url = "yorin-torbox://${ref.infoHash}/1",
            quality = "1080p",
            label = "TorBox · Add-on",
            debrid = DebridRef("TB", ref),
        )
        val started = mutableListOf<MediaStream>()
        val vm = viewModel(
            resolve = { listOf(p2p, torBox) },
            startOffer = { _, offer ->
                started += offer
                offer.copy(url = "https://cdn.example.invalid/dl/Harbor.Lights.S01E02.mkv")
            },
            torrentWarningSeen = { false },
        )
        scope.runCurrent()
        assertEquals(listOf(torBox), started)
        assertEquals("https://cdn.example.invalid/dl/Harbor.Lights.S01E02.mkv", engine.loaded.last().first.url)
        assertNull(vm.state.value.torrentConsent)
    }

    @Test
    fun `failover keeps the start position`() {
        viewModel(episodes = listOf(PlayerEpisode("e1", 1.0, positionMs = 300_000, durationMs = MINUTES_24)))
        scope.runCurrent()
        assertEquals(300_000L, engine.loaded.last().second)
        engine.emit(EngineEvent.Error("HTTP 403"))
        assertEquals(300_000L, engine.loaded.last().second)
    }

    @Test
    fun `verifies resume when the host ignores the start position`() {
        val vm = viewModel(episodes = listOf(PlayerEpisode("e1", 1.0, positionMs = 600_000, durationMs = MINUTES_24)))
        engine.ignoreStart = true
        scope.runCurrent()
        assertEquals(ResumePrompt(600_000), vm.state.value.resumePrompt)
        engine.ready()
        assertEquals(0L, engine.positionMs)

        advance(PlayerViewModel.RESUME_VERIFY_INTERVAL_MS + 1)
        assertEquals(listOf(600_000L), engine.seeks)
        assertEquals(600_000L, engine.positionMs)

        // Reached: no more seeks.
        advance(PlayerViewModel.RESUME_VERIFY_INTERVAL_MS * 4)
        assertEquals(1, engine.seeks.size)
    }

    @Test
    fun `start over seeks to zero and drops the pill`() {
        val vm = viewModel(episodes = listOf(PlayerEpisode("e1", 1.0, positionMs = 600_000, durationMs = MINUTES_24)))
        scope.runCurrent()
        engine.ready()
        vm.startOver()
        assertEquals(0L, engine.positionMs)
        assertNull(vm.state.value.resumePrompt)
    }

    @Test
    fun `positions under the floor are not resumed`() {
        val vm = viewModel(episodes = listOf(PlayerEpisode("e1", 1.0, positionMs = 20_000, durationMs = MINUTES_24)))
        scope.runCurrent()
        assertEquals(0L, engine.loaded.last().second)
        assertNull(vm.state.value.resumePrompt)
    }

    @Test
    fun `up next counts down and can be cancelled`() {
        val vm = viewModel()
        scope.runCurrent()
        engine.ready()
        engine.positionMs = MINUTES_24 - 60_000
        advance(PlayerViewModel.TICK_MS)
        assertEquals("e2", vm.state.value.upNext?.episode?.id)
        assertNull(vm.state.value.upNext?.countdown)

        engine.positionMs = MINUTES_24
        engine.emit(EngineEvent.Ended)
        advance(1)
        assertEquals(5, vm.state.value.upNext?.countdown)
        advance(2_000)
        assertEquals(3, vm.state.value.upNext?.countdown)

        vm.cancelUpNext()
        advance(10_000)
        assertNull(vm.state.value.upNext)
        assertEquals("e1", vm.state.value.episode?.id)
        assertEquals(1, engine.loaded.size)
    }

    @Test
    fun `up next autoplays after the countdown`() {
        val vm = viewModel()
        scope.runCurrent()
        engine.ready()
        engine.positionMs = MINUTES_24
        engine.emit(EngineEvent.Ended)
        advance(PlayerViewModel.UP_NEXT_COUNTDOWN * 1_000L + 1)
        assertEquals("e2", vm.state.value.episode?.id)
        assertEquals(2, engine.loaded.size)
    }

    @Test
    fun `no autoplay when the setting is off`() {
        val vm = viewModel(settings = PlayerSettings(autoplay = false))
        scope.runCurrent()
        engine.ready()
        engine.emit(EngineEvent.Ended)
        advance(10_000)
        assertEquals("e1", vm.state.value.episode?.id)
    }

    @Test
    fun `sub dub switch re-resolves and keeps the position`() {
        var resolves = 0
        val vm = viewModel(
            resolve = {
                resolves++
                listOf(stream("A", StreamKind.SUB), stream("A", StreamKind.DUB))
            },
        )
        scope.runCurrent()
        engine.ready()
        engine.positionMs = 421_000
        assertEquals(StreamKind.SUB, vm.state.value.activeStream?.kind)

        vm.switchKind(StreamKind.DUB)
        scope.runCurrent()
        assertEquals(2, resolves)
        assertEquals(StreamKind.DUB, engine.loaded.last().first.kind)
        assertEquals(421_000L, engine.loaded.last().second)
        assertEquals(listOf(StreamKind.SUB, StreamKind.DUB), vm.state.value.availableKinds)
    }

    @Test
    fun `source switch keeps the position`() {
        val vm = viewModel()
        scope.runCurrent()
        engine.ready()
        engine.positionMs = 90_000
        vm.selectStream(vm.state.value.streams[1])
        assertEquals("B", engine.loaded.last().first.label)
        assertEquals(90_000L, engine.loaded.last().second)
    }

    @Test
    fun `watched fires once`() {
        val watched = mutableListOf<String>()
        val vm = viewModel(onWatched = { watched += it.id })
        scope.runCurrent()
        engine.ready()
        engine.positionMs = (MINUTES_24 * 0.91).toLong()
        advance(PlayerViewModel.TICK_MS)
        engine.positionMs += 5_000
        advance(PlayerViewModel.TICK_MS * 4)
        engine.emit(EngineEvent.Ended)
        advance(1)
        assertEquals(listOf("e1"), watched)
        assertTrue(vm.state.value.episodes.first { it.id == "e1" }.seen)
    }

    @Test
    fun `watched counts from the ending segment`() {
        val watched = mutableListOf<String>()
        viewModel(
            onWatched = { watched += it.id },
            resolve = {
                listOf(stream("A").copy(skips = listOf(SkipSegment(SkipType.ED, 1_300_000, 1_390_000))))
            },
        )
        scope.runCurrent()
        engine.ready()
        engine.positionMs = 1_300_500
        advance(PlayerViewModel.TICK_MS)
        assertEquals(listOf("e1"), watched)
    }

    @Test
    fun `progress is throttled and written on pause`() {
        val writes = mutableListOf<Long>()
        val vm = viewModel(onProgress = { _, p, _ -> writes += p })
        scope.runCurrent()
        engine.ready()
        for (i in 1..80) {
            engine.positionMs += PlayerViewModel.TICK_MS
            advance(PlayerViewModel.TICK_MS)
        }
        // 20 s of playback: one write per 10 s.
        assertEquals(2, writes.size)
        engine.positionMs += 3_000
        vm.pause()
        advance(1)
        assertEquals(3, writes.size)
        assertEquals(engine.positionMs, writes.last())
        // Same position again: not written twice.
        vm.onStop()
        advance(1)
        assertEquals(3, writes.size)
    }

    @Test
    fun `auto-skips enabled segments once and offers a pill for the rest`() {
        val vm = viewModel(
            settings = PlayerSettings(skipModes = SkipModes(intro = SkipMode.AUTO)),
            resolve = {
                listOf(
                    stream("A").copy(
                        skips = listOf(
                            SkipSegment(SkipType.OP, 60_000, 150_000),
                            SkipSegment(SkipType.ED, 1_300_000, 1_390_000),
                        ),
                    ),
                )
            },
        )
        scope.runCurrent()
        engine.ready()
        engine.positionMs = 61_000
        advance(PlayerViewModel.TICK_MS)
        assertEquals(150_000L, engine.positionMs)

        vm.seekTo(70_000)
        advance(PlayerViewModel.TICK_MS)
        assertEquals(70_000L, engine.positionMs)
        assertEquals(SkipType.OP, vm.state.value.skipPill?.type)

        engine.positionMs = 1_310_000
        advance(PlayerViewModel.TICK_MS)
        assertEquals(SkipType.ED, vm.state.value.skipPill?.type)
    }

    @Test
    fun `aniskip fills in when the source has no segments`() {
        val vm = viewModel(malId = 1, skips = listOf(SkipSegment(SkipType.OP, 10_000, 100_000)))
        scope.runCurrent()
        engine.ready()
        advance(PlayerViewModel.TICK_MS * 2)
        assertEquals(listOf(SkipSegment(SkipType.OP, 10_000, 100_000)), vm.state.value.skipSegments)
    }

    @Test
    fun `next and previous follow the episode order`() {
        val vm = viewModel(start = "e2")
        scope.runCurrent()
        assertTrue(vm.state.value.hasPrevious)
        vm.previous()
        scope.runCurrent()
        assertEquals("e1", vm.state.value.episode?.id)
        vm.next()
        scope.runCurrent()
        assertEquals("e2", vm.state.value.episode?.id)
    }

    @Test
    fun `resolver failure dead-ends and retry resolves again`() {
        var calls = 0
        val vm = viewModel(
            resolve = {
                calls++
                if (calls == 1) error("offline") else listOf(stream("A"))
            },
        )
        scope.runCurrent()
        assertEquals(PlayerPhase.FAILED, vm.state.value.phase)
        assertNotNull(vm.state.value.deadEnd)
        vm.retry()
        scope.runCurrent()
        assertEquals(PlayerPhase.LOADING, vm.state.value.phase)
        engine.ready()
        assertEquals(PlayerPhase.PLAYING, vm.state.value.phase)
    }

    private fun subbed(label: String, vararg subtitles: SubtitleRef) = stream(
        label,
    ).copy(subtitles = subtitles.toList())

    @Test
    fun `remembered subtitle language wins and a new pick is remembered`() {
        val chosen = mutableListOf<String>()
        val vm = viewModel(
            resolve = {
                listOf(subbed("A", SubtitleRef("u/en", "English", "en"), SubtitleRef("u/es", "Spanish", "es")))
            },
            rememberedSubtitle = "es",
            onSubtitleChosen = { chosen += it },
        )
        scope.runCurrent()
        assertEquals(1, vm.state.value.selectedSubtitle)
        vm.selectSubtitle(0)
        vm.selectSubtitle(-1)
        assertEquals(listOf("en", "off"), chosen)
    }

    @Test
    fun `OpenSubtitles fills in when the source lacks the preferred language`() {
        val vm = viewModel(
            resolve = { listOf(subbed("A", SubtitleRef("u/es", "Spanish", "es"))) },
            imdbId = "tt123",
            openSubtitles = listOf(SubtitleRef("os/en", "English", "eng")),
        )
        scope.runCurrent()
        val state = vm.state.value
        assertEquals(OpenSubtitlesStatus.LOADED, state.openSubtitles)
        assertEquals(SubtitleOrigin.OPENSUBTITLES, state.subtitles[state.selectedSubtitle].origin)
    }

    @Test
    fun `no OpenSubtitles request when the source has the preferred language`() {
        val vm = viewModel(
            resolve = { listOf(subbed("A", SubtitleRef("u/en", "English", "en"))) },
            imdbId = "tt123",
            openSubtitles = listOf(SubtitleRef("os/en", "English", "eng")),
        )
        scope.runCurrent()
        assertEquals(OpenSubtitlesStatus.IDLE, vm.state.value.openSubtitles)
        assertEquals(1, vm.state.value.subtitles.size)
    }

    @Test
    fun `embedded tracks join the list and their cues reach the overlay`() {
        val vm = viewModel()
        scope.runCurrent()
        engine.ready()
        engine.emit(
            EngineEvent.Tracks(emptyList(), emptyList(), null, listOf(TextTrackOption("2:0", "English", "en"))),
        )
        assertEquals(0, vm.state.value.selectedSubtitle)
        assertEquals("2:0", engine.text)
        engine.positionMs = 5_000
        engine.emit(EngineEvent.Cues(5_000, listOf(mihon.feature.media.core.SubtitleCue(0, 0, "Hi"))))
        assertEquals(listOf("Hi"), vm.cues.value.map { it.text })
    }

    @Test
    fun `remembered audio is applied once tracks arrive`() {
        val session = PlaybackSession(
            mediaId = "m",
            title = "Show",
            kind = PlayerMediaKind.ANIME,
            episodes = episodes,
            startEpisodeId = "e1",
            resolve = { listOf(stream("A")) },
            rememberedAudio = "en",
        )
        val vm = PlayerViewModel(session, engine, PlayerSettings(), { _, _ -> ByteArray(0) }).also { viewModels += it }
        scope.runCurrent()
        engine.ready()
        engine.emit(
            EngineEvent.Tracks(
                emptyList(),
                listOf(AudioOption("0:0", "Japanese", "ja"), AudioOption("1:0", "English", "en")),
                "0:0",
            ),
        )
        assertEquals("1:0", engine.audio)
        assertEquals("1:0", vm.state.value.selectedAudio)
    }

    @Test
    fun `sleep timer pauses after its minutes`() {
        val vm = viewModel()
        scope.runCurrent()
        engine.ready()
        vm.setSleepMinutes(15)
        advance(14 * 60_000L)
        assertTrue(engine.playing)
        advance(60_000L + PlayerViewModel.TICK_MS)
        assertEquals(false, engine.playing)
        assertNull(vm.state.value.sleepTimer)
        assertEquals(PlayerToast.SleepStopped, vm.state.value.toast)
    }

    @Test
    fun `end of episode sleep stops autoplay`() {
        val vm = viewModel()
        scope.runCurrent()
        engine.ready()
        vm.setSleepEndOfEpisode()
        engine.emit(EngineEvent.Ended)
        advance(PlayerViewModel.UP_NEXT_COUNTDOWN * 1_000L + 1_000)
        assertEquals("e1", vm.state.value.episode?.id)
        assertNull(vm.state.value.upNext)
    }

    @Test
    fun `next episode streams are prefetched at 85 percent and reused`() {
        val resolved = mutableListOf<String>()
        val vm = viewModel(resolve = {
            resolved += it.id
            listOf(stream("A"))
        })
        scope.runCurrent()
        engine.ready()
        engine.positionMs = (MINUTES_24 * 0.84).toLong()
        advance(PlayerViewModel.TICK_MS)
        assertEquals(listOf("e1"), resolved)
        engine.positionMs = (MINUTES_24 * 0.86).toLong()
        advance(PlayerViewModel.TICK_MS)
        assertEquals(listOf("e1", "e2"), resolved)
        vm.next()
        scope.runCurrent()
        assertEquals(listOf("e1", "e2"), resolved)
        assertEquals("e2", vm.state.value.episode?.id)
    }

    @Test
    fun `auto-skip offers undo, which goes back without skipping again`() {
        val vm = viewModel(
            settings = PlayerSettings(skipModes = SkipModes(intro = SkipMode.AUTO)),
            resolve = { listOf(stream("A").copy(skips = listOf(SkipSegment(SkipType.OP, 60_000, 150_000)))) },
        )
        scope.runCurrent()
        engine.ready()
        engine.positionMs = 61_000
        advance(PlayerViewModel.TICK_MS)
        val toast = vm.state.value.toast as PlayerToast.Skipped
        assertNotNull(toast.segment)
        vm.undoSkip()
        assertEquals(60_000L, engine.positionMs)
        advance(PlayerViewModel.TICK_MS)
        assertEquals(60_000L, engine.positionMs)
        assertEquals(SkipType.OP, vm.state.value.skipPill?.type)
    }

    @Test
    fun `skip mode off hides the pill`() {
        val vm = viewModel(
            settings = PlayerSettings(skipModes = SkipModes(intro = SkipMode.OFF)),
            resolve = { listOf(stream("A").copy(skips = listOf(SkipSegment(SkipType.OP, 60_000, 150_000)))) },
        )
        scope.runCurrent()
        engine.ready()
        engine.positionMs = 61_000
        advance(PlayerViewModel.TICK_MS)
        assertNull(vm.state.value.skipPill)
        assertEquals(61_000L, engine.positionMs)
    }

    @Test
    fun `two-tap sync sets delay and skew`() {
        val vtt = "WEBVTT\n\n00:00:10.000 --> 00:00:11.000\none\n\n00:01:10.000 --> 00:01:11.000\ntwo\n".toByteArray()
        val vm = viewModel(
            resolve = { listOf(subbed("A", SubtitleRef("u/en", "English", "en"))) },
            subtitleFile = vtt,
        )
        scope.runCurrent()
        engine.ready()
        engine.positionMs = 5_000
        vm.startSubtitleSync()
        assertEquals(SubtitleSyncStep(1, "one"), vm.state.value.subtitleSync)
        engine.positionMs = 12_000
        vm.subtitleSyncTap()
        assertEquals(2, vm.state.value.subtitleSync?.step)
        engine.positionMs = 72_000
        vm.subtitleSyncTap()
        assertNull(vm.state.value.subtitleSync)
        assertEquals(2_000L, vm.state.value.subtitleDelayMs)
        assertEquals(1.0, vm.state.value.subtitleSkew)
    }

    private fun hosted(label: String, host: String, quality: String = "1080p", downloadId: String? = null) =
        MediaStream(url = "https://$host/$label.m3u8", quality = quality, label = label, downloadId = downloadId)

    @Test
    fun `every stream failing asks the fallback once, then dead-ends`() {
        var asked = 0
        val vm = viewModel(
            resolve = { listOf(hosted("A", "one.example")) },
            fallback = {
                asked++
                listOf(hosted("A", "one.example"), hosted("B", "two.example"))
            },
        )
        scope.runCurrent()
        // Anime asks the add-ons while the first stream starts: their streams are listed before anything failed.
        assertEquals(listOf("A", "B"), vm.state.value.streams.map { it.label })
        engine.emit(EngineEvent.Error("HTTP 403"))
        scope.runCurrent()
        assertEquals(listOf("A", "B"), engine.loaded.map { it.first.label })
        assertTrue(vm.state.value.toast is PlayerToast.TryingNext)

        engine.emit(EngineEvent.Error("HTTP 404"))
        scope.runCurrent()
        assertEquals(PlayerPhase.FAILED, vm.state.value.phase)
        assertEquals(1, asked)
    }

    @Test
    fun `a downloaded copy plays first and the online streams are its fallback`() {
        viewModel(
            resolve = { listOf(hosted("Online", "cdn.example"), hosted("Saved", "cdn.example", "480p", "media-1")) },
        )
        scope.runCurrent()
        assertEquals("Saved", engine.loaded.single().first.label)
    }

    @Test
    fun `the remembered stream goes first and dead mirrors last`() {
        val mirrors = MirrorHealth().apply {
            failed("https://dead.example/x")
            failed("https://dead.example/y")
        }
        viewModel(
            resolve = {
                listOf(hosted("A", "dead.example"), hosted("B", "ok.example"), hosted("C", "ok.example", "720p"))
            },
            mirrors = mirrors,
            rememberedLabel = "C",
        )
        scope.runCurrent()
        engine.emit(EngineEvent.Error("HTTP 403"))
        engine.emit(EngineEvent.Error("HTTP 403"))
        assertEquals(listOf("C", "B", "A"), engine.loaded.map { it.first.label })
    }

    @Test
    fun `a stream that stalls mid-play moves on from where it stopped`() {
        viewModel()
        scope.runCurrent()
        engine.ready()
        engine.positionMs = 600_000
        engine.emit(EngineEvent.Buffering(true))
        advance(PlayerViewModel.STALL_TIMEOUT_MS - 1_000)
        assertEquals(1, engine.loaded.size)
        advance(2_000)
        assertEquals("B", engine.loaded.last().first.label)
        assertEquals(600_000L, engine.loaded.last().second)
    }

    @Test
    fun `buffering that recovers does not fail over`() {
        viewModel()
        scope.runCurrent()
        engine.ready()
        engine.emit(EngineEvent.Buffering(true))
        advance(5_000)
        engine.emit(EngineEvent.Buffering(false))
        advance(PlayerViewModel.STALL_TIMEOUT_MS * 2)
        assertEquals(1, engine.loaded.size)
    }

    @Test
    fun `a resolve that times out asks the fallback`() {
        viewModel(
            resolve = {
                kotlinx.coroutines.delay(PlayerViewModel.RESOLVE_TIMEOUT_MS * 2)
                emptyList()
            },
            fallback = { listOf(hosted("Addon", "addon.example")) },
        )
        advance(PlayerViewModel.RESOLVE_TIMEOUT_MS + 1)
        scope.runCurrent()
        assertEquals("Addon", engine.loaded.single().first.label)
    }

    private class FakeEngine : PlayerEngine {
        override val supportsMkv = true
        override var listener: ((EngineEvent) -> Unit)? = null
        val loaded = mutableListOf<Pair<MediaStream, Long>>()
        val seeks = mutableListOf<Long>()
        var positionMs = 0L
        var durationMs = 0L
        var playing = false
        var ignoreStart = false
        var text: String? = null
        var audio: String? = null

        override fun load(stream: MediaStream, startPositionMs: Long) {
            loaded += stream to startPositionMs
            positionMs = if (ignoreStart) 0 else startPositionMs
            durationMs = 0
            playing = false
        }

        fun ready(duration: Long = MINUTES_24) {
            durationMs = duration
            playing = true
            emit(EngineEvent.Ready)
            emit(EngineEvent.PlayingChanged(true))
        }

        fun emit(event: EngineEvent) {
            listener?.invoke(event)
        }

        override fun play() {
            playing = true
            emit(EngineEvent.PlayingChanged(true))
        }

        override fun pause() {
            playing = false
            emit(EngineEvent.PlayingChanged(false))
        }

        override fun seekTo(positionMs: Long) {
            seeks += positionMs
            this.positionMs = positionMs
        }

        override fun setSpeed(speed: Float) = Unit
        override fun selectQuality(height: Int?) = Unit
        override fun selectAudio(id: String?) {
            audio = id
        }

        override fun selectText(id: String?) {
            text = id
        }
        override fun position() = PlayerPosition(positionMs, durationMs, positionMs)
        override fun isPlaying() = playing
        override fun stop() {
            playing = false
        }

        override fun release() = Unit
    }

    companion object {
        const val MINUTES_24 = 24 * 60_000L
    }

    // region Play button

    @Test
    fun `paused while opening stays paused with Play showing`() {
        val vm = viewModel()
        scope.runCurrent()
        assertTrue(vm.state.value.showsSpinner)
        vm.togglePlay()
        assertEquals(false, vm.state.value.playRequested)
        assertEquals(false, vm.state.value.showsSpinner)
        engine.emit(EngineEvent.Ready)
        assertEquals(PlayerPhase.PAUSED, vm.state.value.phase)
        assertEquals(false, vm.state.value.showsSpinner)
        // No start watchdog failover for a paused stream.
        advance(PlayerViewModel.START_TIMEOUT_MS * 2)
        assertEquals(1, engine.loaded.size)
        vm.togglePlay()
        assertEquals(PlayerPhase.PLAYING, vm.state.value.phase)
    }

    @Test
    fun `buffering while paused shows Play and never fails over`() {
        val vm = viewModel()
        scope.runCurrent()
        engine.ready()
        vm.pause()
        engine.emit(EngineEvent.Buffering(true))
        assertEquals(PlayerPhase.PAUSED, vm.state.value.phase)
        assertEquals(false, vm.state.value.showsSpinner)
        advance(PlayerViewModel.STALL_TIMEOUT_MS * 2)
        assertEquals(1, engine.loaded.size)
    }

    @Test
    fun `pausing during a stall shows Play at once`() {
        val vm = viewModel()
        scope.runCurrent()
        engine.ready()
        engine.emit(EngineEvent.Buffering(true))
        assertTrue(vm.state.value.showsSpinner)
        vm.togglePlay()
        assertEquals(PlayerPhase.PAUSED, vm.state.value.phase)
        assertEquals(false, vm.state.value.showsSpinner)
    }

    // endregion

    // region Sub / Dub

    @Test
    fun `the source is asked in the chosen kind and a missing dub falls back with a toast`() {
        val asked = mutableListOf<StreamKind?>()
        val vm = viewModel(
            preferredKind = StreamKind.DUB,
            resolveKind = { _, kind ->
                asked += kind
                if (kind == StreamKind.DUB) emptyList() else listOf(stream("A", StreamKind.SUB))
            },
        )
        scope.runCurrent()
        assertEquals(listOf(StreamKind.DUB, StreamKind.SUB), asked)
        assertEquals(StreamKind.SUB, engine.loaded.last().first.kind)
        assertEquals(PlayerToast.KindFallback(StreamKind.DUB, StreamKind.SUB), vm.state.value.toast)
    }

    @Test
    fun `switching asks the source in the new kind and stores the title's choice`() {
        val chosen = mutableListOf<StreamKind>()
        val vm = viewModel(
            preferredKind = StreamKind.SUB,
            offersSubAndDub = true,
            resolveKind = { _, kind -> listOf(stream("A", kind ?: StreamKind.SUB)) },
            onKindChosen = { chosen += it },
        )
        scope.runCurrent()
        engine.ready()
        assertEquals(listOf(StreamKind.SUB, StreamKind.DUB), vm.state.value.availableKinds)
        vm.switchKind(StreamKind.DUB)
        scope.runCurrent()
        assertEquals(StreamKind.DUB, engine.loaded.last().first.kind)
        assertEquals(listOf(StreamKind.DUB), chosen)
        assertEquals(StreamKind.DUB, vm.state.value.kind)
    }

    @Test
    fun `a stream with both audio tracks starts on the chosen one and switches in place`() {
        val vm = viewModel(
            preferredKind = StreamKind.DUB,
            resolve = { listOf(MediaStream("https://cdn.example/dual.m3u8", label = "Dual Audio")) },
        )
        scope.runCurrent()
        engine.ready()
        engine.emit(
            EngineEvent.Tracks(
                qualities = emptyList(),
                audio = listOf(AudioOption("0:0", "Japanese", "ja"), AudioOption("1:0", "English", "en")),
                selectedAudio = "0:0",
            ),
        )
        assertEquals("1:0", engine.audio)
        assertEquals(StreamKind.DUB, vm.state.value.kind)
        vm.switchKind(StreamKind.SUB)
        assertEquals("0:0", engine.audio)
        assertEquals(1, engine.loaded.size)
    }

    // endregion

    @Test
    fun `movies and anime films play as one video, series keep their episodes`() {
        assertTrue(viewModel(episodes = episodes.take(1), kind = PlayerMediaKind.MOVIE).state.value.single)
        assertTrue(viewModel(episodes = episodes.take(1), kind = PlayerMediaKind.ANIME).state.value.single)
        assertEquals(false, viewModel(kind = PlayerMediaKind.ANIME).state.value.single)
        assertEquals(false, viewModel(episodes = episodes.take(1), kind = PlayerMediaKind.TV).state.value.single)
    }
}
