import MediaCore
import SwiftUI

/// The title page: backdrop, logo, facts, overview, Play or Resume (first focus), the library toggle, the season
/// chips that swap the episode row, and the cast.
struct TVTitleView: View {
    @Environment(TVModel.self) private var app
    @Environment(\.tvPlay) private var play
    @State private var model: TVTitleModel
    @State private var showOverview = false
    @State private var presented: TVPresentedPlayback?
    @State private var picker: TVPickerContext?
    @State private var choosingMatch = false
    @FocusState private var focus: TVFocusID?
    @State private var memory = TVFocusMemory()

    init(item: TVItem) {
        _model = State(initialValue: TVTitleModel(item: item))
    }

    private var accent: Color {
        model.item.mode.accent
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            TVBackdrop(url: model.item.backdrop ?? model.item.poster)
                .ignoresSafeArea()
            TVScrims().ignoresSafeArea()
            Color.black.opacity(0.28).ignoresSafeArea()
            content.disabled(picker != nil)
        }
        .background(TVTheme.background)
        .ignoresSafeArea()
        .environment(\.tvFocus, $focus)
        .environment(\.tvInset, TVTheme.contentInset)
        .environment(\.tvAccent, accent)
        .environment(\.tvRestore) { memory.item(in: $0) }
        .defaultFocus($focus, .item("title.play"))
        .onChange(of: focus) { _, new in
            if case let .item(id) = new, let row = id.split(separator: "/").first, id.contains("/") {
                memory.report(row: String(row), item: id)
            }
        }
        .task {
            await model.load(database: app.database)
            #if DEBUG
                await debugOpen()
            #endif
        }
        .sheet(isPresented: $showOverview) { TVTextSheet(title: model.item.title, text: model.item.overview ?? "") }
        .sheet(isPresented: $choosingMatch) { TVMatchSheet(model: model) }
        .fullScreenCover(
            item: $presented,
            onDismiss: { Task { await model.load(database: app.database, reload: true) } }
        ) {
            TVPlayerScreen(session: $0.session)
        }
        .overlay(alignment: .trailing) {
            if let picker {
                TVStreamPicker(
                    title: model.isMovie ? "Where to watch" : "Where to watch \(picker.episodeLabel)",
                    subtitle: model.item.title,
                    lookup: picker.lookup,
                    anime: model.isAnime,
                    remembered: TVStreamMemory.label(mediaID: model.mediaID),
                    onPick: { choice in
                        self.picker = nil
                        if let provider = choice.provider {
                            TVStreamMemory.remember(provider, mediaID: model.mediaID)
                        }
                        Task { await start(episodeID: picker.episodeID, picked: choice.streams) }
                    },
                    onPlayBest: {
                        self.picker = nil
                        Task { await start(episodeID: picker.episodeID) }
                    },
                    close: { self.picker = nil; focus = .item("title.sources") }
                )
                .transition(.move(edge: .trailing))
                .onAppear { focus = .item("picker.playBest") }
            }
        }
        .animation(.easeOut(duration: 0.25), value: picker?.episodeID)
        .alert("Yorin", isPresented: Binding(
            get: { model.notice != nil },
            set: {
                if !$0 {
                    model.notice = nil
                }
            }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.notice ?? "")
        }
    }

    @ViewBuilder
    private var content: some View {
        if case let .failed(message) = model.phase, model.seasons.isEmpty, model.item.overview == nil {
            TVErrorState(what: message) { Task { await model.retry(database: app.database) } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: TVTheme.space2) {
                        header
                        seasonChips.id("title.seasons")
                        episodesRow.id("title.episodes")
                        castRow.id("title.cast")
                    }
                    .padding(.bottom, TVTheme.safeVertical)
                }
                #if DEBUG
                .task { await debugScroll(proxy) }
                #endif
            }
        }
    }

    #if DEBUG
        /// `-tvScrollTo seasons|episodes|cast` scrolls the page for screenshots.
        private func debugScroll(_ proxy: ScrollViewProxy) async {
            guard TVSeed.enabled, let target = TVSeed.value("-tvScrollTo") else { return }
            try? await Task.sleep(for: .seconds(5))
            withAnimation(nil) { proxy.scrollTo("title.\(target)", anchor: .top) }
        }
    #endif

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: TVTheme.space2) {
            Spacer(minLength: 0)
            if let eyebrow = model.item.eyebrow {
                Text(eyebrow.uppercased())
                    .font(TVTheme.Fonts.captionMedium).tracking(1.5).foregroundStyle(accent)
            }
            TVTitleLockup(title: model.item.title, logo: model.item.logo, maxHeight: 170)
            if !model.item.facts.isEmpty {
                Text(model.item.factsLine)
                    .font(TVTheme.Fonts.bodyMedium).foregroundStyle(TVTheme.secondary).lineLimit(1)
            }
            overview
            buttons.padding(.top, TVTheme.space2)
        }
        .frame(maxWidth: 1000, alignment: .leading)
        .frame(height: 760, alignment: .bottomLeading)
        .padding(.leading, TVTheme.contentInset)
        .padding(.bottom, TVTheme.space2)
        .focusSection()
    }

    @ViewBuilder
    private var overview: some View {
        if let text = model.item.overview, !text.isEmpty {
            if text.count > 200 {
                Button { showOverview = true } label: {
                    Text(text)
                        .font(TVTheme.Fonts.body)
                        .foregroundStyle(TVTheme.text.opacity(0.9))
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .tvFocusable("title.overview")
                .accessibilityHint("Shows the full text")
            } else {
                Text(text)
                    .font(TVTheme.Fonts.body)
                    .foregroundStyle(TVTheme.text.opacity(0.9))
                    .lineLimit(3)
            }
        } else if model.phase.isLoading {
            RoundedRectangle(cornerRadius: 8).fill(TVTheme.surface).frame(width: 800, height: 84).tvShimmer()
        }
    }

    private var buttons: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: TVTheme.space3) {
                Button { Task { await start(episodeID: model.resumeEpisode?.episodeID) } } label: {
                    Label(model.busy ?? model.playTitle, systemImage: "play.fill").font(TVTheme.Fonts.button)
                }
                .buttonStyle(TVPrimaryButtonStyle())
                .tvFocusable("title.play")
                if model.isAnime {
                    watchFromMenu
                    if model.matchNote != nil {
                        Button("Choose another match") { choosingMatch = true }
                            .font(TVTheme.Fonts.button).buttonStyle(.bordered)
                            .tvFocusable("title.match")
                    }
                }
                Button { Task { await openPicker(episodeID: model.resumeEpisode?.episodeID) } } label: {
                    Label("Where to watch", systemImage: "point.3.connected.trianglepath.dotted")
                        .font(TVTheme.Fonts.button)
                }
                .buttonStyle(.bordered)
                .tvFocusable("title.sources")
                Button {
                    Task { await model.toggleLibrary(app: app) }
                } label: {
                    Label(
                        model.inLibrary ? "In library" : "Add to library",
                        systemImage: model.inLibrary ? "checkmark" : "plus"
                    )
                    .font(TVTheme.Fonts.button)
                }
                .buttonStyle(.bordered)
                .tvFocusable("title.library")
                if model.offersMoveToAnime {
                    Button("Move to Anime") { Task { await model.moveToAnime(app: app) } }
                        .font(TVTheme.Fonts.button).buttonStyle(.bordered)
                        .tvFocusable("title.moveAnime")
                }
                if let trailer = model.trailerID, !model.isAnime {
                    Button { openTrailer(trailer) } label: {
                        Label("Trailer", systemImage: "film").font(TVTheme.Fonts.button)
                    }
                    .buttonStyle(.bordered)
                    .tvFocusable("title.trailer")
                }
            }
            .padding(.vertical, TVTheme.space2)
            .padding(.horizontal, 4)
        }
        .scrollClipDisabled()
        .focusSection()
    }

    private var watchFromMenu: some View {
        let sources = model.watchSources(app: app)
        let current = sources.first { $0.id == model.watchSourceID }?.name
        return Menu {
            ForEach(sources) { source in
                Button(source.needsPhone ? "\(source.name) · Needs a phone" : source.name) {
                    Task { await model.watchFrom(source.id, app: app) }
                }
                .disabled(source.needsPhone)
            }
            if sources.isEmpty {
                Text("No video sources. Send them from your iPhone.")
            }
        } label: {
            Label(current.map { "Watching from \($0)" } ?? "Watch from", systemImage: "chevron.down")
                .font(TVTheme.Fonts.button)
        }
        .buttonStyle(.bordered)
        .tvFocusable("title.watchFrom")
    }

    // MARK: Actions

    private func start(episodeID: Int64?, picked: [MediaStream]? = nil) async {
        do {
            let session = try await model.session(episodeID: episodeID, picked: picked, app: app)
            presented = TVPresentedPlayback(session: session)
        } catch {
            model.notice = TVPlayerModel.text(error)
        }
    }

    private func openPicker(episodeID: Int64?) async {
        do {
            let (lookup, _, record) = try await model.lookup(for: episodeID, app: app)
            let label = record.seasonNumber > 0
                ? "S\(Int(record.seasonNumber))·E\(Int(record.episodeNumber))" : "E\(Int(record.episodeNumber))"
            picker = TVPickerContext(lookup: lookup, episodeID: record.id, episodeLabel: label)
        } catch {
            model.notice = TVPlayerModel.text(error)
        }
    }

    private func openTrailer(_ id: String) {
        guard let url = URL(string: id.hasPrefix("http") ? id : "https://www.youtube.com/watch?v=\(id)") else { return }
        UIApplication.shared.open(url, options: [:]) { opened in
            if !opened {
                Task { @MainActor in model.notice = "Install YouTube on this Apple TV to watch trailers." }
            }
        }
    }

    #if DEBUG
        /// `-tvOpenPicker`: opens Where to watch once the page has loaded.
        private func debugOpen() async {
            guard TVSeed.enabled, CommandLine.arguments.contains("-tvOpenPicker") else { return }
            try? await Task.sleep(for: .seconds(2))
            await openPicker(episodeID: model.resumeEpisode?.episodeID)
        }
    #endif

    // MARK: Seasons, episodes, cast

    @ViewBuilder
    private var seasonChips: some View {
        if model.seasons.count > 1 {
            VStack(alignment: .leading, spacing: TVTheme.space2) {
                TVSectionTitle(text: "Seasons").padding(.leading, TVTheme.contentInset)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: TVTheme.space2) {
                        ForEach(model.seasons) { season in
                            TVChip(
                                title: season.name,
                                selected: season.number == model.selectedSeason,
                                id: "seasons/s\(season.number)"
                            ) {
                                withAnimation(.easeOut(duration: 0.2)) { model.selectedSeason = season.number }
                            }
                        }
                    }
                    .padding(.vertical, TVTheme.space2)
                }
                .contentMargins(.leading, TVTheme.contentInset, for: .scrollContent)
                .contentMargins(.trailing, TVTheme.safeSide, for: .scrollContent)
                .scrollClipDisabled()
            }
            .focusSection()
        }
    }

    @ViewBuilder
    private var episodesRow: some View {
        if model.phase.isLoading, model.seasons.isEmpty, !model.isMovie {
            TVSkeletonRow(style: .still, count: 4)
        } else if !model.episodes.isEmpty, !model.isMovie {
            TVRow(
                key: "episodes.\(model.selectedSeason)",
                title: "Episodes",
                items: model.episodes.map(episodeItem),
                style: .still,
                resumes: true,
                actions: { item in
                    [TVCardAction(title: "Where to watch", systemImage: "point.3.connected.trianglepath.dotted") {
                        Task { await openPicker(episodeID: item.resumeEpisodeID) }
                    }]
                }
            )
            .environment(\.tvPlay) { item in Task { await start(episodeID: item.resumeEpisodeID) } }
            .id("episodes.\(model.selectedSeason)")
        }
    }

    private func episodeItem(_ episode: TVEpisode) -> TVItem {
        var item = model.item
        item.idOverride = "ep:\(episode.season)x\(episode.number)"
        item.title = "\(episode.label) · \(episode.title)"
        item.still = episode.still ?? model.item.backdrop ?? model.item.poster
        item.caption = episode.runtime ?? " "
        item.facts = []
        item.progress = episode.progress
        item.watched = episode.watched
        item.resumeEpisodeID = episode.episodeID
        return item
    }

    @ViewBuilder
    private var castRow: some View {
        if !model.cast.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                TVSectionTitle(text: "Cast").padding(.leading, TVTheme.contentInset)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: TVTheme.space3) {
                        ForEach(model.cast) { member in
                            TVCastCard(member: member, rowKey: "cast")
                        }
                    }
                    .padding(.vertical, TVTheme.space4)
                }
                .contentMargins(.leading, TVTheme.contentInset, for: .scrollContent)
                .contentMargins(.trailing, TVTheme.safeSide, for: .scrollContent)
                .scrollClipDisabled()
            }
            .focusSection()
        }
    }
}

/// The full overview (or any long text) in a sheet; Menu closes it.
struct TVTextSheet: View {
    let title: String
    let text: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: TVTheme.space3) {
                Text(title).font(TVTheme.Fonts.headline).foregroundStyle(TVTheme.text)
                Text(text).font(TVTheme.Fonts.body).foregroundStyle(TVTheme.text.opacity(0.9))
            }
            .frame(maxWidth: 1200, alignment: .leading)
            .padding(TVTheme.space6)
            .focusable()
        }
        .background(TVTheme.background)
    }
}
