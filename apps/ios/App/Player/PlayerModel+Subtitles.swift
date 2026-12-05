import Foundation
import MediaCore

/// Subtitles: the source's tracks, embedded HLS renditions and OpenSubtitles, all drawn by our overlay from one
/// `CueIndex` with one delay, skew and style. Per-title memory and the preferred languages pick the start track.
extension PlayerModel {
    var memoryKey: String {
        TitleTrackMemory.key(mediaID: session.mediaID, title: session.title)
    }

    /// Every track the viewer can pick: the stream's, the embedded renditions, then OpenSubtitles results, the
    /// SubtitleCat tracks loaded and the viewer's own files.
    var allSubtitleTracks: [SubtitleRef] {
        let online = onlineSubtitles + catSubtitles
        return subtitleTracks + online.filter { online in !subtitleTracks.contains { $0.url == online.url } }
            + customSubtitles
    }

    /// Tracks that don't come from the stream's host (online providers, loaded files): fetched without its headers.
    func isOwnSubtitle(_ ref: SubtitleRef) -> Bool {
        onlineSubtitles.contains(ref) || catSubtitles.contains(ref) || customSubtitles.contains(ref)
    }

    /// The stream's own tracks plus its embedded renditions.
    func refreshSubtitleTracks() {
        let embedded = engine.subtitleOptions.map { option in
            SubtitleSelection.embeddedRef(index: option.id, name: option.name, lang: option.language)
        }
        subtitleTracks = (activeStream?.subtitles ?? []) + embedded
    }

    /// Picks the start track for the stream; keeps the current track across stream switches (same label and
    /// language) and leaves a track the viewer chose alone.
    func applyDefaultSubtitle() {
        let current = selectedSubtitle
        if let current,
           let same = allSubtitleTracks.first(where: { $0.label == current.label && $0.lang == current.lang }) {
            if same != current {
                selectSubtitle(same, user: false)
            }
            return
        }
        guard !subtitleUserChosen else { return }
        let memory = trackMemory.choice(for: memoryKey)
        let result = SubtitleSelection.pick(
            tracks: allSubtitleTracks,
            kind: currentKind,
            memory: memory,
            preferred: settings.subtitleLanguages
        )
        switch result.pick {
        case let .track(ref): selectSubtitle(ref, user: false)
        case .off, .none: selectSubtitle(nil, user: false)
        }
        if result.wantsOnline, settings.onlineSubtitlesAuto, onlineState == .idle {
            Task { await loadOnlineSubtitles(auto: true) }
        }
    }

    /// Audio renditions or embedded subtitles became known.
    func tracksChanged() {
        audioOptions = engine.audioOptions
        selectedAudioID = engine.selectedAudioID
        if !audioApplied, !audioOptions.isEmpty {
            audioApplied = true
            let memory = trackMemory.choice(for: memoryKey)
            let rememberedTrack = memory?.audioName != nil || memory?.audioLang != nil
            // An anime stream with the original audio and a dub starts on the track of the title's Sub / Dub choice
            // (a track the viewer picked for the title still wins).
            let byKind = audioTracksOfferBoth && !rememberedTrack
            let id = byKind ? kindAudioTrack(wantedKind) : SubtitleSelection.pickAudio(
                audioOptions,
                memory: memory,
                preference: settings.audioPreference,
                preferred: settings.subtitleLanguages
            )
            if let id, id != selectedAudioID {
                engine.selectAudio(id)
                selectedAudioID = engine.selectedAudioID ?? id
            }
            if audioTracksOfferBoth, !subtitleUserChosen {
                applyKindToSubtitles(currentKind)
            }
        }
        let before = subtitleTracks
        refreshSubtitleTracks()
        if subtitleTracks != before, selectedSubtitle == nil {
            applyDefaultSubtitle()
        }
    }

    /// The viewer's audio choice, remembered for the title.
    func chooseAudio(_ id: Int) {
        selectAudio(id)
        guard let option = audioOptions.first(where: { $0.id == id }) else { return }
        trackMemory.update(memoryKey) { choice in
            choice.audioName = option.name
            choice.audioLang = option.language
        }
    }

    /// The viewer's subtitle choice (nil = off), remembered for the title.
    func chooseSubtitle(_ ref: SubtitleRef?) {
        selectSubtitle(ref, user: true)
    }

    /// Shows `ref`: embedded renditions through the legible output, the rest downloaded with the stream's headers
    /// (some subtitle hosts refuse requests without them) and parsed. nil turns subtitles off.
    func selectSubtitle(_ ref: SubtitleRef?, user: Bool = true) {
        selectedSubtitle = ref
        cues = nil
        legible.reset()
        subtitleOnEngine = false
        if user {
            subtitleUserChosen = true
            trackMemory.update(memoryKey) { choice in
                choice.subtitleOff = ref == nil
                choice.subtitleLang = ref?.lang ?? (ref == nil ? choice.subtitleLang : nil)
                choice.subtitleLabel = ref?.label
            }
        }
        guard let ref else {
            engine.selectSubtitleOption(nil)
            return
        }
        if let index = SubtitleSelection.embeddedIndex(ref) {
            engine.selectSubtitleOption(index)
            cues = CueIndex(cues: [])
            return
        }
        engine.selectSubtitleOption(nil)
        guard let url = URL(string: ref.url) else { return }
        let headers = isOwnSubtitle(ref) ? [:] : activeStream?.headers ?? [:]
        let fetch = fetch
        let onEngine = engine.rendersExternalSubtitle(ref)
        subtitleOnEngine = onEngine
        Task { [weak self] in
            do {
                let data = try await fetch(url, headers)
                guard let self, selectedSubtitle == ref else { return }
                if onEngine {
                    try showOnEngine(data, url: url, ref: ref)
                    return
                }
                let document = SubtitleParser.parse(data: data)
                cues = CueIndex(cues: document.cues)
                if document.cues.isEmpty {
                    flash("\(ref.label) has no lines")
                }
            } catch {
                guard let self, selectedSubtitle == ref else { return }
                flash("Could not load \(ref.label) subtitles")
            }
        }
    }

    /// C on the keyboard: off, or back to the remembered / preferred track.
    func toggleSubtitles() {
        if selectedSubtitle != nil {
            chooseSubtitle(nil)
            flash("Subtitles off")
            return
        }
        let memory = trackMemory.choice(for: memoryKey)
        let languages = SubtitleSelection.onlineLanguages(memory: memory, preferred: settings.subtitleLanguages)
        let pick = languages.lazy.compactMap { SubtitleSelection.best(in: self.allSubtitleTracks, lang: $0) }.first
        guard let ref = pick ?? allSubtitleTracks.first else {
            flash("No subtitles")
            return
        }
        chooseSubtitle(ref)
        flash("Subtitles: \(ref.label)")
    }

    func receiveLegible(_ lines: [String], atMs time: Int64) {
        guard let selected = selectedSubtitle, SubtitleSelection.embeddedIndex(selected) != nil else { return }
        legible.receive(lines: lines, atMs: time)
        cues = CueIndex(cues: legible.cues)
    }

    func setSubtitleDelay(_ ms: Int64) {
        subtitleDelayMs = min(max(ms, -30000), 30000)
        syncEngineSubtitleTiming()
    }

    // MARK: OpenSubtitles

    /// Season and episode for the series URL; movies send neither.
    var onlineEpisodeRef: (season: Int?, episode: Int?) {
        guard session.kind != .movie else { return (nil, nil) }
        return (episode.season ?? 1, Int(episode.number))
    }

    /// Asks OpenSubtitles once per episode. `auto` also switches to the best result in a wanted language when the
    /// viewer hasn't picked a track.
    func loadOnlineSubtitles(auto: Bool = false) async {
        guard onlineState == .idle || onlineState == .unavailable else { return }
        let episodeID = episode.id
        onlineState = .loading
        var imdb = session.imdbID
        if imdb == nil, let lookup = session.externalIDs {
            imdb = await lookup()[MediaExternalProvider.imdb]
        }
        guard episode.id == episodeID else { return }
        guard let imdb, !imdb.isEmpty else {
            onlineState = .unavailable
            return
        }
        let ref = onlineEpisodeRef
        let results = await onlineSubtitleSearch(imdb, ref.season, ref.episode)
        guard episode.id == episodeID else { return }
        let languages = SubtitleSelection.onlineLanguages(
            memory: trackMemory.choice(for: memoryKey),
            preferred: settings.subtitleLanguages
        )
        onlineSubtitles = Self.sortedOnline(results, languages: languages)
        onlineState = .loaded
        guard auto, !subtitleUserChosen else { return }
        let hasWanted = selectedSubtitle.map { current in
            languages.contains { SubtitleSelection.matches(current, lang: $0) }
        } ?? false
        if !hasWanted, let best = SubtitleSelection.bestOnline(onlineSubtitles, languages: languages) {
            selectSubtitle(best, user: false)
            flash("Subtitles: \(best.label) · OpenSubtitles")
        }
    }

    /// Wanted languages first (in order), then the rest by name.
    static func sortedOnline(_ results: [SubtitleRef], languages: [String]) -> [SubtitleRef] {
        results.enumerated().sorted { lhs, rhs in
            let left = languages.firstIndex { SubtitleSelection.matches(lhs.element, lang: $0) } ?? Int.max
            let right = languages.firstIndex { SubtitleSelection.matches(rhs.element, lang: $0) } ?? Int.max
            if left != right {
                return left < right
            }
            return lhs.offset < rhs.offset
        }
        .map(\.element)
    }

    // MARK: Two-tap sync

    func markSync(_ mark: SubtitleSyncSession.Mark) {
        Haptics.play(.press)
        guard let result = syncSession.mark(
            mark,
            atMs: engine.positionMs,
            delayMs: subtitleDelayMs,
            skew: subtitleSkew
        ) else { return }
        subtitleDelayMs = result.delayMs
        subtitleSkew = result.skew
        syncEngineSubtitleTiming()
        let speed = abs(result.skew - 1) > 0.0005 ? String(format: " · speed %.3f×", result.skew) : ""
        flash(String(format: "Subtitles synced · %+.1f s", Double(result.delayMs) / 1000) + speed)
    }

    func resetSync() {
        syncSession.reset()
        subtitleSkew = 1
        subtitleDelayMs = 0
        syncEngineSubtitleTiming()
    }

    /// Per episode: the online list, the viewer's pick and the sync points start over; delay and skew stay, since
    /// a title's subtitles tend to be off the same way.
    func resetSubtitleState() {
        onlineSubtitles = []
        onlineState = .idle
        customSubtitles = []
        catState = .idle
        catReleases = []
        catDownloads = [:]
        catSubtitles = []
        catError = nil
        subtitleUserChosen = false
        audioApplied = false
        syncSession.reset()
        legible.reset()
    }
}

/// Subtitles the engine draws itself (mpv: ASS/SSA with libass, embedded styled and picture tracks).
extension PlayerModel {
    /// Hands a downloaded ASS/SSA file to the engine; the overlay stays empty.
    func showOnEngine(_ data: Data, url: URL, ref: SubtitleRef) throws {
        var file = url
        if !url.isFileURL {
            let name = "sub-\(abs(ref.url.hashValue)).\(PlaybackEngineRouter.isStyled(ref) ? "ass" : "srt")"
            file = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            try data.write(to: file, options: .atomic)
        }
        cues = CueIndex(cues: [])
        engine.showExternalSubtitle(file: file, ref: ref)
    }

    /// A new item is open: the engine forgot its external track, and engine changes move a track between the
    /// engine and the overlay. Timing goes to the engine again too.
    func engineSubtitleReady() {
        syncEngineSubtitleTiming()
        guard let ref = selectedSubtitle, SubtitleSelection.embeddedIndex(ref) == nil else { return }
        if subtitleOnEngine || engine.rendersExternalSubtitle(ref) {
            selectSubtitle(ref, user: false)
        }
    }

    func syncEngineSubtitleTiming() {
        engine.setSubtitleTiming(delayMs: subtitleDelayMs, skew: subtitleSkew)
    }
}
