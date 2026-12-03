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
                if currentTab == .episodes, !kind.usesMovieLayout {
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
        .showKind(kind, base: basePalette)
        .task {
            await model.load(app: app)
            await model.loadWatchChoices(app: app)
            await refreshTrackedCount()
            if let id = model.media?.id {
                continueHint = await WatchPositionSync.hint(mediaID: id, app: app)
            }
            #if DEBUG
                if MediaDebugSeed.autoPlay {
                    play(nil)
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
                    play(kind.usesMovieLayout ? model.movieEpisode : nil)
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
                    if let movie = model.movieEpisode {
                        MediaMovieDownloadButton(episodeID: movie.id) { startDownload(movie) }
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
                    subtitle: TitleAliases.shared.otherName(model.title, kind: TitleAliases.kind(model.mediaKind))
                )
                .padding(.top, 16)
            }
            actions.padding(.top, 16)
            continueHintButton
            if let text = model.longDescription {
                ShowDescription(text: text)
            }
            if !model.shownGenres.isEmpty {
                ShowGenreChips(genres: model.shownGenres).padding(.top, 12)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            libraryTile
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
            if !kind.isAnime, let trailer = model.trailerURL {
                Button {
                    openURL(trailer)
                } label: {
                    ShowActionTile(title: "Trailer", filled: false) { Image(systemName: "play.rectangle") }
                }
                .buttonStyle(.plain)
            }
            if let url = model.webURL {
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
        }
        .padding(.horizontal, 16)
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

    @ViewBuilder
    private var overflowMenu: some View {
        Button("Refresh", systemImage: "arrow.clockwise") {
            Task { await model.load(app: app) }
        }
        if model.media != nil, !model.episodes.isEmpty {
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
        }
        if model.inLibrary {
            Button("Edit categories", systemImage: "folder") { editCategories() }
        }
        if model.media != nil {
            Button("Tracking", systemImage: "arrow.triangle.2.circlepath") { showingTracking = true }
        }
        if model.media != nil, model.isAnime, !model.isStremio, !model.isAniList, model.info != nil,
           !model.anilistLinked {
            Button("Match with AniList", systemImage: "link") { matchingAniList = true }
        }
        if app.account.isSignedIn, let media = model.media {
            Button("Recommend to a friend", systemImage: "paperplane") { recommend(media) }
        }
        ShareLink(item: shareText) { Label("Share", systemImage: "square.and.arrow.up") }
        if let url = model.webURL {
            Button("Open in browser", systemImage: "safari") { openURL(url) }
        }
    }

    private func recommend(_ media: MediaRecord) {
        Task {
            let ids = await (try? app.database.externalIDs(mediaID: media.id ?? 0)) ?? [:]
            recommending = RecommendTarget(item: SharedTitle(media: media, externalIDs: ids), kind: CloudKeys.kind(media.kind))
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
                withAnimation { notice = error.localizedDescription }
                try? await Task.sleep(for: .seconds(3))
                withAnimation { notice = nil }
            }
        }
    }

    private func play(_ episode: PlayerEpisode?, startOver: Bool = false, streams: [MediaStream]? = nil) {
        Haptics.play(.press)
        Task {
            do {
                playback = try await model.session(
                    app: app,
                    episode: episode ?? model.resumeEpisode,
                    startOver: startOver,
                    incognito: preferences.incognitoMode,
                    streams: streams
                )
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
            Label(model.playLabel, systemImage: "play.fill")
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
    /// "Continue at 12:31 · iPad": another device's position, which Resume continues from.
    @ViewBuilder
    private var continueHintButton: some View {
        if let hint = continueHint, let episode = model.continueHintEpisode(hint) {
            Button {
                play(episode)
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

    private func startDownload(_ episode: PlayerEpisode) {
        guard let item = model.downloadItem(for: episode) else { return }
        MediaDownloadCenter.shared.download(item)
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
