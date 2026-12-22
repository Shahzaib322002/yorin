import MangaData
import MediaCore
import SwiftUI
import YorinAccount

/// A title's page. Anime seasons switch in place (docs/anime-seasons.md): the page is rebuilt for the picked
/// season's entry on the same source while the navigation stack stays as it was.
struct MediaDetailView: View {
    private struct Shown: Hashable {
        var target: MediaTarget
        var anilistID: Int64?
        var franchise: AnimeSeasonList?
    }

    @State private var shown: Shown

    init(target: MediaTarget) {
        _shown = State(initialValue: Shown(target: target))
    }

    var body: some View {
        MediaDetailPage(
            target: shown.target,
            seasonAniListID: shown.anilistID,
            franchise: shown.franchise
        ) { target, season, list in
            shown = Shown(target: target, anilistID: season.id, franchise: list)
        } switchSource: { target in
            shown = Shown(target: target)
        }
        .id(shown.target)
    }
}

/// A title's show page (media-detail-v2): the manga page's skeleton in the kind's accent (anime pink, TV purple,
/// movie gold). Anime and TV: the art behind a manga-style header with one fact per line; movies (and anime films):
/// a letterboxed hero with the poster over its foot, the tagline, rating pills and one big Play. Then the action row
/// (Library · Tracking · Trailer · WebView), the description, genres and the tabs. The ••• menu holds the rest.
struct MediaDetailPage: View {
    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.navigate) private var navigate
    @Environment(\.openURL) private var openURL
    @Environment(\.palette) private var basePalette
    @State private var model: MediaDetailModel
    @State private var playback: PresentedPlayback?
    @State private var picking: PlayerEpisode?
    /// The episode "Download from…" is open for.
    @State private var choosingDownload: PlayerEpisode?
    /// Play pressed with "Ask where to watch": Where to watch is open for this episode.
    @State private var askingPlay: AskedPlay?
    /// Continue with last source is checking that the source has the episode.
    @State private var startingFromSource = false
    /// The rest of a bulk download waiting for "Download from…" (asked once, for the first episode).
    @State private var pendingBulk: [PlayerEpisode] = []
    @State private var tab: ShowTab?
    @State private var resolving: Int64?
    @State private var resolvingSimilar: String?
    @State private var notice: String?
    @State private var showingTracking = false
    @State private var categorizing: [MediaLibraryItem]?
    /// "Continue at 12:31 · iPad" when another device set the latest position.
    @State private var continueHint: WatchContinueHint?
    /// Opens another season of the franchise in place (`MediaDetailView`).
    let switchSeason: (MediaTarget, AnimeSeason, AnimeSeasonList) -> Void
    /// Reopens the page where "Watching from" moved the title.
    let switchSource: (MediaTarget) -> Void
    @State private var switchingSource = false
    @State private var matchingAniList = false
    @State private var recommending: RecommendTarget?
    @State private var customizing = false
    private let animeLayout = TitleLayout(.anime)
    private let moviesLayout = TitleLayout(.movies)

    init(
        target: MediaTarget,
        seasonAniListID: Int64? = nil,
        franchise: AnimeSeasonList? = nil,
        switchSeason: @escaping (MediaTarget, AnimeSeason, AnimeSeasonList) -> Void = { _, _, _ in },
        switchSource: @escaping (MediaTarget) -> Void = { _ in }
    ) {
        _model = State(initialValue: MediaDetailModel(
            target: target,
            seasonAniListID: seasonAniListID,
            franchise: franchise
        ))
        self.switchSeason = switchSeason
        self.switchSource = switchSource
    }

    private var kind: ShowKind {
        model.showKind
    }

    /// Anime has its own title page layout; movies and TV share one.
    private var titleKind: TitlePageKind {
        kind.isAnime ? .anime : .movies
    }

    private var pageLayout: TitlePageLayout {
        (kind.isAnime ? animeLayout : moviesLayout).value
    }

    private var currentTab: ShowTab {
        let tabs = model.tabs
        if let tab, tabs.contains(tab) {
            return tab
        }
        return tabs.first ?? .details
    }

    private var tabBinding: Binding<ShowTab> {
        Binding { currentTab } set: { tab = $0 }
    }

    /// The title "English titles" picks; anime only.
    private var displayTitle: String {
        TitleAliases.shared.display(model.title, kind: TitleAliases.kind(model.mediaKind))
    }

    var body: some View {
        ShowScaffold(
            title: displayTitle,
            hero: model.hero,
            tabs: model.tabs,
            selected: tabBinding
        ) { layout in
            header(layout)
        } content: { tab in
            tabContent(tab)
        } overlay: {
            VStack(spacing: 10) {
                if let notice {
                    Text(notice)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .glassBackground(.regularMaterial, in: Capsule())
                        .toastTransition()
                }
                if currentTab == .episodes, !kind.usesMovieLayout, model.selectingEpisodes {
                    selectionBar
                        .padding(.bottom, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if currentTab == .episodes, !kind.usesMovieLayout {
                    if model.media != nil, !model.watchChoices.isEmpty {
                        WatchingFromMenu(
                            choices: model.watchChoices,
                            current: model.watchFrom,
                            switching: switchingSource,
                            onPick: watchFrom
                        )
                        .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
                    }
                    HStack(spacing: 10) {
                        if model.showsSubDub, model.media != nil, !model.episodes.isEmpty {
                            subDubToggle
                                .shadow(color: .black.opacity(0.2), radius: 10, y: 5)
                        }
                        playCapsule
                    }
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        } menu: {
            overflowMenu
        }
        .topRight(
            share: pageLayout.topShare
                ? AnyView(ShareLink(item: shareText) { Image(systemName: "square.and.arrow.up") })
                : nil,
            tint: pageLayout.iconColor == .white ? .primary : nil
        )
        .titlePageEditor(titleKind, isPresented: $customizing) {
            TitlePreviewContent(
                title: displayTitle,
                otherTitle: TitleAliases.shared.otherName(model.title, kind: TitleAliases.kind(model.mediaKind)),
                details: model.facts.prefix(3).map { ($0.icon, $0.text) },
                inLibrary: model.inLibrary,
                cover: AnyView(MediaPoster(title: displayTitle, coverURL: model.posterURL, cornerRadius: 6))
            )
        }
        .showKind(kind, base: basePalette)
        .onChange(of: app.continueOn.revision) { Task { await refreshContinueHint() } }
        .task {
            await model.load(app: app)
            // A Continue watching card asked: Where to watch for its episode, with the note.
            if let pending = PendingPlayAsk.shared.take(sourceID: model.target.sourceID, url: model.target.url),
               let episode = MediaPlaybackBuilder.playerEpisodes(model.episodes)
                   .first(where: { $0.id == pending.episodeID }) ?? model.resumeEpisode {
                askingPlay = AskedPlay(episode: episode, note: pending.note)
            }
            await model.loadWatchChoices(app: app)
            await refreshTrackedCount()
            await refreshContinueHint()
            #if DEBUG
                if MediaDebugSeed.autoPlay {
                    play(nil, asked: true)
                }
                if let debugTab = TVDebugSeed.tab {
                    tab = debugTab
                }
                if TVDebugSeed.opensPicker {
                    picking = kind.usesMovieLayout ? model.movieEpisode : model.resumeEpisode
                }
                if TVDebugSeed.opensTracking {
                    showingTracking = true
                }
                if MediaDownloadDebug.playsOnOpen {
                    play(kind.usesMovieLayout ? model.movieEpisode : nil, asked: true)
                }
                if MediaDownloadDebug.downloadsOnOpen {
                    let targets = kind.usesMovieLayout ? [model.movieEpisode].compactMap(\.self)
                        : Array(model.shownEpisodes.prefix(2))
                    for episode in targets {
                        startDownload(episode)
                    }
                }
            #endif
        }
        .task(id: app.mediaTracking.revision) { await refreshTrackedCount() }
        .task(id: currentTab) {
            if currentTab == .moreLikeThis {
                await model.loadSimilar(app: app)
            }
        }
        .refreshable { await model.load(app: app) }
        .webViewSheet(page: $model.challenge) { await model.load(app: app) }
        .mediaPlayback($playback)
        .sheet(item: $picking) { episode in
            MediaSourcePicker(model: model, episode: episode) { streams in
                picking = nil
                play(episode, streams: streams)
            }
            .presentationDetents([.medium, .large])
            .formSheetSizing()
            .showKind(kind, base: basePalette)
        }
        .sheet(item: $askingPlay) { asked in
            MediaSourcePicker(
                model: model,
                episode: asked.episode,
                quickStart: PlayQuickStart(
                    remembered: rememberedSource,
                    note: asked.note,
                    continueWithRemembered: {
                        askingPlay = nil
                        if let source = rememberedSource {
                            playFrom(source, asked.episode, startOver: asked.startOver)
                        }
                    },
                    playBest: {
                        askingPlay = nil
                        play(asked.episode, startOver: asked.startOver, asked: true, prefersRemembered: false)
                    }
                )
            ) { streams in
                askingPlay = nil
                play(asked.episode, startOver: asked.startOver, streams: streams)
            }
            .presentationDetents([.medium, .large])
            .formSheetSizing()
            .showKind(kind, base: basePalette)
        }
        .sheet(item: $choosingDownload, onDismiss: { pendingBulk = [] }) { episode in
            MediaSourcePicker(model: model, episode: episode, purpose: .download) { streams in
                choosingDownload = nil
                guard let stream = streams.first else { return }
                DownloadSourceMemory.shared.remember(stream.label, mediaID: model.media?.id)
                enqueueDownload(episode, from: stream)
                // A bulk download asked once: the rest follow from the remembered source, in order.
                let rest = pendingBulk
                pendingBulk = []
                for next in rest {
                    enqueueDownload(next, from: nil)
                }
            }
            .presentationDetents([.medium, .large])
            .formSheetSizing()
            .showKind(kind, base: basePalette)
        }
        .sheet(item: $recommending) { target in
            NavigationStack { RecommendSheet(item: target.item, kind: target.kind) }
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $matchingAniList) {
            AniListMatchSheet(title: model.title) { entry in
                Task { await model.linkAniList(entry, app: app) }
            }
            .presentationDetents([.medium, .large])
            .formSheetSizing()
        }
        .sheet(isPresented: $showingTracking) {
            if let id = model.media?.id {
                MediaTrackingSheet(mediaID: id, title: model.title, kind: model.mediaKind)
                    .presentationDetents([.medium, .large])
                    .formSheetSizing()
                    .showKind(kind, base: basePalette)
            }
        }
        .sheet(item: Binding { categorizing.map(CategorizingItems.init) } set: { categorizing = $0?.items }) { held in
            MediaCategoriesSheet(items: held.items) { checks in
                applyCategories(checks, to: held.items)
            }
            .presentationDetents([.medium, .large])
            .formSheetSizing()
            .showKind(kind, base: basePalette)
        }
        .onChange(of: app.mediaTracking.sheetRequest) { _, request in
            if let request, request == model.media?.id {
                app.mediaTracking.sheetRequest = nil
                showingTracking = true
            }
        }
        .alert(
            "Something went wrong",
            isPresented: Binding { model.error != nil && !model.loading && model.media != nil }
                set: {
                    if !$0 {
                        model.error = nil
                    }
                }
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.error ?? "")
        }
        .overlay {
            if model.media == nil {
                if let error = model.error {
                    ContentUnavailableView(
                        "Couldn't load",
                        systemImage: "wifi.exclamationmark",
                        description: Text(error)
                    )
                } else if model.loading {
                    ProgressView().tint(kind.accent)
                }
            }
        }
    }

    // MARK: Header

    private func header(_ layout: ShowLayout) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if kind.usesMovieLayout {
                ShowHeader(
                    title: model.title,
                    cover: model.posterURL,
                    kindLabel: kind.label,
                    facts: model.movieFactsList,
                    rating: nil
                )
                .padding(.top, 16)
                ShowMovieExtras(tagline: model.tmdb?.tagline, ratings: model.info?.ratings ?? [])
                if model.media != nil, !model.episodes.isEmpty {
                    if model.showsSubDub {
                        subDubToggle
                            .frame(maxWidth: .infinity)
                            .padding(.top, 16)
                    }
                    ShowPlayButton(
                        title: model.moviePlayTitle,
                        progress: model.movieProgress,
                        play: { play(model.movieEpisode) },
                        choose: { picking = model.movieEpisode }
                    )
                    .padding(.top, 16)
                    if let movie = model.movieEpisode, !model.isLocalVideo {
                        MediaMovieDownloadButton(
                            episodeID: movie.id,
                            source: model.choosesDownloadSource
                                ? DownloadSourceMemory.shared.label(mediaID: model.media?.id) : nil,
                            start: { startDownload(movie) },
                            chooseSource: model.choosesDownloadSource ? { chooseDownloadSource(movie) } : nil
                        )
                        .padding(.top, 10)
                    }
                }
                AnimeSeasonSection(model: model, switchSeason: switchSeason)
            } else {
                ShowHeader(
                    title: displayTitle,
                    cover: model.posterURL,
                    kindLabel: kind.label,
                    facts: model.facts,
                    rating: model.info?.rating,
                    subtitle: TitlePageLayout.otherTitle(
                        shown: displayTitle,
                        other: TitleAliases.shared.otherName(model.title, kind: TitleAliases.kind(model.mediaKind)),
                        enabled: pageLayout.showOtherTitle
                    )
                )
                .padding(.top, 16)
            }
            actions.padding(.top, 16)
            continueHintButton
            moveToAnimeButton
            if let text = model.longDescription {
                ShowDescription(text: text)
            }
            if !model.shownGenres.isEmpty {
                ShowGenreChips(genres: model.shownGenres).padding(.top, 12)
            }
        }
    }

    private var actions: some View {
        TitleActionBar(layout: pageLayout, available: barAvailable) { action in
            switch action {
            case .library: AnyView(libraryTile)
            case .tracking: AnyView(trackingButton)
            case .trailer where !kind.isAnime: model.trailerURL.map { AnyView(trailerButton($0)) }
            case .webView: model.webURL.map { AnyView(webViewTile($0)) }
            case .share:
                AnyView(ShareLink(item: shareText) {
                    ActionLabel(title: "Share", filled: false) { Image(systemName: "square.and.arrow.up").font(.title3)
                    }
                }
                .buttonStyle(.plain))
            case .download where model.media != nil && !model.episodes.isEmpty && !model.isLocalVideo:
                AnyView(downloadButton)
            case .selectChapters where model.media != nil && !model.episodes.isEmpty && !kind.usesMovieLayout:
                AnyView(Button(action: startSelecting) {
                    ActionLabel(title: "Select", filled: false) { Image(systemName: "checkmark.circle").font(.title3) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Select episodes"))
            default: nil
            }
        }
        .padding(.horizontal, 16)
    }

    /// The bar actions this title can show: no trailer, web page or episodes leaves those buttons out.
    private var barAvailable: Set<TitleAction> {
        var available = Set(TitleAction.available(for: titleKind))
        if kind.isAnime || model.trailerURL == nil { available.remove(.trailer) }
        if model.webURL == nil { available.remove(.webView) }
        if model.media == nil || model.episodes.isEmpty {
            available.subtract([.download, .selectChapters])
        }
        // Local video files are already on the device: nothing to download (the fork hides download UI for them).
        if model.isLocalVideo {
            available.subtract([.download, .selectChapters])
        }
        if kind.usesMovieLayout { available.remove(.selectChapters) }
        return available
    }

    /// The ⋯ menu's version of the bar-only actions, for the ones the bar doesn't show.
    private var barActionEntries: [TitleAction: AnyView] {
        var actions: [TitleAction: AnyView] = [:]
        if model.media != nil {
            actions[.library] = AnyView(Button(
                model.inLibrary ? "Remove from library" : "Add to library",
                systemImage: model.inLibrary ? "heart.slash" : "heart"
            ) {
                Task { await model.toggleLibrary(database: app.database) }
            })
        }
        if let trailer = model.trailerURL, !kind.isAnime {
            actions[.trailer] = AnyView(Button("Trailer", systemImage: "play.rectangle") { openURL(trailer) })
        }
        if let url = model.webURL {
            actions[.webView] = AnyView(Button("WebView", systemImage: "globe") { navigate(.webView(url)) })
        }
        return actions
    }

    private var trackingButton: some View {
        Button {
            showingTracking = true
        } label: {
            ShowActionTile(
                title: model.trackedCount == 0 ? "Tracking"
                    : model.trackedCount == 1 ? "1 tracker" : "\(model.trackedCount) trackers",
                filled: model.trackedCount > 0
            ) {
                Image(systemName: model.trackedCount > 0 ? "checkmark" : "arrow.triangle.2.circlepath")
            }
        }
        .buttonStyle(.plain)
        .disabled(model.media == nil)
    }

    private func trailerButton(_ trailer: URL) -> some View {
        Button {
            openURL(trailer)
        } label: {
            ShowActionTile(title: "Trailer", filled: false) { Image(systemName: "play.rectangle") }
        }
        .buttonStyle(.plain)
    }

    private func webViewTile(_ url: URL) -> some View {
        ShowActionTile(title: "WebView", filled: false) { Image(systemName: "globe") }
            .onTapGesture { navigate(.webView(url)) }
            .onLongPressGesture {
                Haptics.play(.press)
                openURL(url)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("WebView")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default) { navigate(.webView(url)) }
            .accessibilityAction(named: "Open in browser") { openURL(url) }
    }

    /// The bar's Download: a movie downloads at once, a series offers the bulk choices.
    @ViewBuilder
    private var downloadButton: some View {
        let label = ActionLabel(title: "Download", filled: false) {
            Image(systemName: "arrow.down.circle").font(.title3)
        }
        if kind.usesMovieLayout, let movie = model.movieEpisode {
            Button { startDownload(movie) } label: { label }
                .buttonStyle(.plain)
                .accessibilityLabel("Download")
        } else {
            Menu { downloadChoices } label: { label }
                .buttonStyle(.plain)
                .accessibilityLabel("Download")
        }
    }

    @ViewBuilder
    private var downloadChoices: some View {
        ForEach(EpisodeBulkDownload.allCases, id: \.self) { choice in
            Button(choice.title) { bulkDownload(model.bulkDownloadEpisodes(choice)) }
        }
        Button("Select episodes", systemImage: "checkmark.circle") { startSelecting() }
    }

    private func startSelecting() {
        tab = .episodes
        Motion.animate(.snappy) {
            model.selectedEpisodes = []
            model.selectingEpisodes = true
        }
    }

    /// Adds on tap; once in the library a tap removes it and a long press edits its categories.
    private var libraryTile: some View {
        ShowActionTile(title: model.inLibrary ? "In library" : "Add to library", filled: model.inLibrary) {
            Image(systemName: model.inLibrary ? "heart.fill" : "heart")
                .contentTransition(.symbolEffect(.replace))
        }
        .onTapGesture {
            Task { await model.toggleLibrary(database: app.database) }
        }
        .onLongPressGesture {
            guard model.inLibrary else { return }
            Haptics.play(.press)
            editCategories()
        }
        .opacity(model.media == nil ? 0.5 : 1)
        .allowsHitTesting(model.media != nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.inLibrary ? "In library" : "Add to library")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default) { Task { await model.toggleLibrary(database: app.database) } }
    }

    private var overflowMenu: some View {
        TitleMenu(
            layout: pageLayout,
            entries: menuEntries,
            inBar: pageLayout.shownButtons(available: barAvailable),
            actions: barActionEntries,
            customize: { customizing = true }
        )
    }

    /// The ⋯ menu's entries in their default order; `TitleMenu` arranges and hides them as the layout says.
    private var menuEntries: [TitleMenuEntry] {
        var entries = [TitleMenuEntry("refresh") {
            Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.load(app: app) } }
        }]
        if model.media != nil, !model.episodes.isEmpty {
            entries.append(TitleMenuEntry("markWatched") {
                if kind.usesMovieLayout {
                    let watched = model.movieEpisode?.seen ?? false
                    Button(
                        watched ? "Mark as unwatched" : "Mark as watched",
                        systemImage: watched ? "circle" : "checkmark.circle"
                    ) {
                        Task { await model.markAll(seen: !watched, database: app.database) }
                    }
                } else {
                    Button("Mark all as watched", systemImage: "checkmark.circle") {
                        Task { await model.markAll(seen: true, database: app.database) }
                    }
                    Button("Mark all as unwatched", systemImage: "circle") {
                        Task { await model.markAll(seen: false, database: app.database) }
                    }
                }
            })
            if !kind.usesMovieLayout {
                entries.append(TitleMenuEntry("download") {
                    Menu("Download", systemImage: "arrow.down.circle") { downloadChoices }
                })
            }
        }
        if model.inLibrary {
            entries.append(TitleMenuEntry("editCategories") {
                Button("Edit categories", systemImage: "folder") { editCategories() }
            })
        }
        if model.media != nil {
            entries.append(TitleMenuEntry("tracking") {
                Button("Tracking", systemImage: "arrow.triangle.2.circlepath") { showingTracking = true }
            })
        }
        if model.media != nil, model.isAnime, !model.isStremio, !model.isAniList, model.info != nil,
           !model.anilistLinked {
            entries.append(TitleMenuEntry("matchAniList") {
                Button("Match with AniList", systemImage: "link") { matchingAniList = true }
            })
        }
        if app.account.isSignedIn, let media = model.media {
            entries.append(TitleMenuEntry("recommend") {
                Button("Recommend to a friend", systemImage: "paperplane") { recommend(media) }
            })
        }
        entries.append(TitleMenuEntry("share") {
            ShareLink(item: shareText) { Label("Share", systemImage: "square.and.arrow.up") }
        })
        if let url = model.webURL {
            entries.append(TitleMenuEntry("openBrowser") {
                Button("Open in browser", systemImage: "safari") { openURL(url) }
            })
        }
        return entries
    }

    private func recommend(_ media: MediaRecord) {
        Task {
            let ids = await (try? app.database.externalIDs(mediaID: media.id ?? 0)) ?? [:]
            recommending = RecommendTarget(
                item: SharedTitle(media: media, externalIDs: ids),
                kind: CloudKeys.kind(media.kind)
            )
        }
    }

    private var shareText: String {
        if let url = model.webURL {
            return "\(model.title) \(url.absoluteString)"
        }
        return model.title
    }

    // MARK: Tabs

    @ViewBuilder
    private func tabContent(_ tab: ShowTab) -> some View {
        switch tab {
        case .episodes:
            MediaEpisodesTab(
                model: model,
                play: { play($0) },
                playFromStart: { play($0, startOver: true) },
                chooseSource: { picking = $0 },
                download: { startDownload($0) },
                chooseDownloadSource: model.choosesDownloadSource ? { chooseDownloadSource($0) } : nil,
                bulkDownload: { bulkDownload(model.bulkDownloadEpisodes($0)) },
                switchSeason: switchSeason
            )
        case .moreLikeThis:
            ShowMoreLikeThisTab(
                titles: model.similar,
                loading: model.similarLoading,
                open: openSimilar,
                resolving: resolvingSimilar
            )
        case .cast:
            ShowCastTab(
                characters: model.isAnime ? model.anilist?.characters ?? [] : [],
                people: model.tmdb?.cast ?? [],
                names: model.cinemeta?.cast ?? []
            )
        case .relations:
            ShowRelationsTab(relations: model.info?.relations ?? [], resolving: resolving, open: open)
        case .details:
            ShowDetailsTab(details: ShowDetails(info: model.info, source: ShowDetails.SourceFacts(
                name: model.isStremio ? nil : app.media.sourceName(id: model.target.sourceID),
                status: model.detail?.status,
                studios: model.detail?.studios ?? [],
                type: model.detail?.item.type,
                genres: model.genres
            )))
        }
    }

    // MARK: Play

    /// "Watching from": moves the title to the picked source and reopens the page there; a source without the title
    /// says so and leaves it where it was.
    private func watchFrom(_ choice: WatchChoice) {
        guard let media = model.media else { return }
        switchingSource = true
        Task {
            defer { switchingSource = false }
            do {
                let target = try await MediaSourceSwitcher.switchTo(
                    choice,
                    media: media,
                    currentName: MediaSourceSwitcher.name(of: model.watchFrom, in: model.watchChoices),
                    app: app
                )
                Haptics.play(.success)
                if target.sourceID != model.target.sourceID || target.url != model.target.url {
                    switchSource(target)
                } else {
                    // Same page (add-ons only on an AniList title): redraw the choice.
                    model.watchChoices = model.watchChoices
                }
            } catch {
                Haptics.play(.failure)
                // The chip is back at once; only the message waits.
                switchingSource = false
                withAnimation { notice = error.localizedDescription }
                try? await Task.sleep(for: .seconds(3))
                withAnimation { notice = nil }
            }
        }
    }

    /// The source this title last played on.
    private var rememberedSource: String? {
        LastSourcePlay.remembered(
            app: app,
            mediaID: model.media?.id,
            entryURL: model.target.url,
            isStremio: model.isStremio
        )
    }

    /// Play, as Settings → Watching → When I press Play says (`PlayPress.decide`): Continue with last source (the
    /// default) starts the remembered source at once, or opens Where to watch without one; Always ask opens Where to
    /// watch, with Continue with … and Play best match on top; `asked` (those rows, a picked stream) plays at once.
    private func play(
        _ episode: PlayerEpisode?,
        startOver: Bool = false,
        streams: [MediaStream]? = nil,
        asked: Bool = false,
        prefersRemembered: Bool = true
    ) {
        if streams == nil, !asked, let target = episode ?? model.resumeEpisode {
            switch PlayPress.decide(PlayerSettings.shared.playPress, remembered: rememberedSource) {
            case let .ask(note):
                Haptics.play(.press)
                askingPlay = AskedPlay(episode: target, startOver: startOver, note: note)
                return
            case let .playFrom(source):
                playFrom(source, target, startOver: startOver)
                return
            case .playBest:
                break
            }
        }
        Haptics.play(.press)
        Task {
            do {
                playback = try await model.session(
                    app: app,
                    episode: episode ?? model.resumeEpisode,
                    startOver: startOver,
                    incognito: preferences.incognitoMode,
                    streams: streams,
                    prefersRemembered: prefersRemembered
                )
            } catch {
                model.error = error.localizedDescription
            }
        }
    }

    /// Continue with last source: `source`'s best stream for the episode, no sheet. Where to watch opens with a note
    /// when the source doesn't have the episode or none of its streams starts, never another source.
    private func playFrom(_ source: String, _ episode: PlayerEpisode, startOver: Bool) {
        guard !startingFromSource else { return }
        Haptics.play(.press)
        startingFromSource = true
        Task {
            defer { startingFromSource = false }
            do {
                let presented = try await model.session(
                    app: app,
                    episode: episode,
                    startOver: startOver,
                    incognito: preferences.incognitoMode
                )
                switch await LastSourcePlay.lock(presented.session, to: source) {
                case let .ask(note):
                    askingPlay = AskedPlay(episode: episode, startOver: startOver, note: note)
                case var .play(session):
                    session.callbacks.onSourceFailed = { failed, source in
                        playback = nil
                        Task {
                            // After the player's cover is gone.
                            try? await Task.sleep(for: .milliseconds(700))
                            askingPlay = AskedPlay(episode: failed, note: PlayPress.failedNote(source))
                        }
                    }
                    playback = PresentedPlayback(session: session)
                }
            } catch {
                model.error = error.localizedDescription
            }
        }
    }
}

// MARK: Play capsule

extension MediaDetailPage {
    @ViewBuilder
    private var playCapsule: some View {
        if model.media != nil, !model.episodes.isEmpty {
            Label {
                Text(model.playLabel)
            } icon: {
                if startingFromSource {
                    ProgressView().tint(kind.onAccent)
                } else {
                    Image(systemName: "play.fill")
                }
            }
            .font(.headline)
            .foregroundStyle(kind.onAccent)
            .padding(.horizontal, 26)
            .padding(.vertical, 14)
            .background(kind.accent, in: Capsule())
            .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
            .contentShape(Capsule())
            .onTapGesture { play(nil) }
            .onLongPressGesture {
                Haptics.play(.press)
                picking = model.resumeEpisode
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: "Choose source") { picking = model.resumeEpisode }
        }
    }

    private var subDubToggle: some View {
        ShowSubDubToggle(selection: model.kind, accent: kind.accent, onAccent: kind.onAccent) { choice in
            withAnimation(.snappy(duration: 0.2)) { model.chooseKind(choice) }
        }
    }
}

// MARK: Navigation and sheets

extension MediaDetailPage {
    /// "This is an anime · Move to Anime": a Stremio title the library keeps as TV or a movie that AniList knows
    /// (`docs/stremio-anime-detect.md`).
    @ViewBuilder
    private var moveToAnimeButton: some View {
        if model.animeSuggestion != nil {
            Button {
                Task { await model.moveToAnime(database: app.database) }
            } label: {
                HStack(spacing: 6) {
                    Text("This is an anime").foregroundStyle(.secondary)
                    Text("Move to Anime").foregroundStyle(ShowKind.anime.accent)
                }
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(ShowKind.anime.accent.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .accessibilityIdentifier("media.moveToAnime")
        }
    }

    /// The newest of the folder sync's position and what an account device is playing now (Continue on).
    private func refreshContinueHint() async {
        guard let media = model.media, let id = media.id else { return }
        let folder = await WatchPositionSync.hint(mediaID: id, app: app)
        var live: WatchContinueHint?
        let key = CloudKeys.media(source: media.sourceID, url: media.url)
        if let record = await app.continueOn.hintRecord(itemKey: key) {
            let offset = app.account.clockOffset
            live = WatchPositionSync.hint(
                from: record,
                media: media,
                episodes: model.episodes,
                nowMs: app.nowPlaying.serverNowMs,
                offset: offset
            )
        }
        continueHint = WatchPositionSync.newest(folder, live)
    }

    /// Continues the hint's episode; a now-playing position is saved here first, so every way to play starts there.
    private func continueFromHint(_ hint: WatchContinueHint, episode: PlayerEpisode) {
        guard hint.savesPosition else {
            play(episode)
            return
        }
        Task {
            try? await app.database.saveProgress(
                episodeID: episode.id,
                MediaProgress(positionMs: hint.positionMs, durationMs: episode.durationMs)
            )
            await model.reloadEpisodes(database: app.database)
            play(model.continueHintEpisode(hint) ?? episode)
        }
    }

    /// "Continue at 12:31 · iPad": another device's position, which Resume continues from.
    @ViewBuilder
    private var continueHintButton: some View {
        if let hint = continueHint, let episode = model.continueHintEpisode(hint) {
            Button {
                continueFromHint(hint, episode: episode)
            } label: {
                Label(hint.text, systemImage: "ipad.and.iphone")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(kind.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(kind.accent.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.top, 12)
        }
    }

    /// Download: a Stremio title asks "Download from…" the first time (playing never starts from here); later
    /// episodes use the remembered source.
    private func startDownload(_ episode: PlayerEpisode) {
        if model.needsDownloadSourceChoice {
            choosingDownload = episode
            return
        }
        enqueueDownload(episode, from: nil)
    }

    /// "Download…" and "Download selected": the episodes are queued in watching order (the queue's limits decide
    /// how many run at once). A title without a remembered "Download from…" source asks once, for the first.
    private func bulkDownload(_ episodes: [PlayerEpisode]) {
        guard let first = episodes.first else {
            show("Nothing new to download")
            return
        }
        if model.needsDownloadSourceChoice {
            pendingBulk = Array(episodes.dropFirst())
            choosingDownload = first
            return
        }
        for episode in episodes {
            enqueueDownload(episode, from: nil)
        }
        if !(MediaDownloadSettings.shared.wifiOnly && MediaDownloadCenter.shared.network.expensive) {
            show(episodes.count == 1 ? "Downloading 1 episode" : "Downloading \(episodes.count) episodes")
        }
    }

    /// Selecting episodes: Done, the count, All and Download selected, where Play sits otherwise.
    private var selectionBar: some View {
        let count = model.selectedEpisodes.count
        return HStack(spacing: 6) {
            Button("Done") {
                Motion.animate(.snappy) { model.endSelecting() }
            }
            .font(.headline)
            .padding(.horizontal, 12)
            Text("\(count) selected")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 84)
            Button {
                Haptics.play(.selection)
                let all = Set(model.shownEpisodes.map(\.id))
                model.selectedEpisodes = model.selectedEpisodes.isSuperset(of: all) ? [] : all
            } label: {
                Image(systemName: "checklist")
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 40, height: 40)
            }
            .accessibilityLabel("Select all")
            Button {
                let chosen = model.selectedDownloadEpisodes
                Motion.animate(.snappy) { model.endSelecting() }
                bulkDownload(chosen)
            } label: {
                Label("Download", systemImage: "arrow.down.circle.fill")
                    .font(.headline)
                    .foregroundStyle(kind.onAccent)
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .background(kind.accent, in: Capsule())
            }
            .disabled(count == 0)
            .opacity(count == 0 ? 0.5 : 1)
            .accessibilityLabel("Download selected")
            .accessibilityIdentifier("episodes.downloadSelected")
        }
        .buttonStyle(.plain)
        .padding(4)
        .glassBackground(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.15), radius: 10, y: 5)
    }

    /// "Change download source…": the chooser again; the pick becomes the title's source.
    private func chooseDownloadSource(_ episode: PlayerEpisode) {
        if let item = MediaDownloadCenter.shared.item(episodeID: episode.id), item.phase == .failed {
            MediaDownloadCenter.shared.delete(item.id)
        }
        choosingDownload = episode
    }

    private func enqueueDownload(_ episode: PlayerEpisode, from stream: MediaStream?) {
        guard let item = model.downloadItem(for: episode) else { return }
        MediaDownloadCenter.shared.download(item, from: stream)
        let center = MediaDownloadCenter.shared
        if MediaDownloadSettings.shared.wifiOnly, center.network.expensive {
            show("Downloads when you're on Wi-Fi")
        }
    }

    /// Looks a related title up on the installed sources: a match opens its page, otherwise AniList's info page.
    private func open(_ relation: ShowRelation) {
        Haptics.play(.press)
        resolving = relation.anilistID
        Task {
            let match = await RelationFinder.find(
                relation,
                preferredSourceID: model.target.sourceID,
                media: app.media
            )
            resolving = nil
            if let match {
                navigate(.mediaDetail(MediaTarget(
                    sourceID: match.sourceID,
                    url: match.item.url,
                    title: match.item.title,
                    coverURL: match.item.cover
                )))
            } else {
                navigate(.mediaAniList(id: relation.anilistID, title: relation.title, cover: relation.cover))
            }
        }
    }

    private func openSimilar(_ title: ShowSimilarTitle) {
        Haptics.play(.press)
        resolvingSimilar = title.id
        Task {
            let target = await ShowSimilarLoader.target(for: title)
            resolvingSimilar = nil
            if let target {
                navigate(.mediaDetail(target))
            } else {
                show("Couldn't find this title")
            }
        }
    }

    private func editCategories() {
        guard let media = model.media, let id = media.id else { return }
        Task {
            let categories = await (try? app.database.mediaCategoryIDs(mediaID: id)) ?? []
            categorizing = [MediaLibraryItem(id: id, title: media.title, kind: media.kind, categoryIDs: categories)]
        }
    }

    private func applyCategories(_ checks: [Int64: MediaCategoryCheck], to items: [MediaLibraryItem]) {
        let changes = MediaCategorySelection.apply(checks, to: items)
        Task {
            for (id, categories) in changes {
                try? await app.database.setMediaCategories(mediaID: id, categories)
            }
            MediaModeStore.shared.libraryChanged()
        }
    }

    private func refreshTrackedCount() async {
        guard let id = model.media?.id else { return }
        model.trackedCount = await app.mediaTracking.trackedCount(mediaID: id)
    }

    private func show(_ text: String) {
        Haptics.play(.selection)
        Motion.animate { notice = text }
        Task {
            try? await Task.sleep(for: .seconds(2))
            if notice == text {
                Motion.animate { notice = nil }
            }
        }
    }
}

/// The titles the categories sheet is open for, as a sheet item.
private struct CategorizingItems: Identifiable {
    let items: [MediaLibraryItem]

    var id: [Int64] {
        items.map(\.id)
    }
}
