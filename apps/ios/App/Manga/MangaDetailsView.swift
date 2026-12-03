import MangaCore
import MangaData
import SwiftUI
import YorinAccount

/// J2K's manga details: header, actions, description, then the chapter list and its tools.
struct MangaDetailsView: View {
    let mangaID: Int64

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.palette) private var palette
    @Environment(\.navigate) private var navigate
    @Environment(\.colorScheme) private var colorScheme
    @State var model: MangaDetailsModel
    @State private var selection: Set<Int64> = []
    @State private var selecting = false
    @State private var showingCategories = false
    @State private var showingChapterOptions = false
    @State private var showingTracking = false
    @State private var showingShareCard = false
    @State private var socialSheet: SocialSheet? // Friends builds: suggest to a friend
    @State private var recommending: RecommendTarget? // Yorin account: recommend to a friend
    @State private var duplicates = DuplicateCheck()
    @State var recommendations = RecommendationsModel()
    /// The manga as the source has it while the edit sheet is open.
    @State private var editing: MangaRecord?
    /// The categories a just-removed manga was in, while the "Removed from library" undo shows.
    @State private var removedFrom: Set<Int64>?
    /// Where the header row is on screen, for the backdrop behind it.
    @State private var headerTop: CGFloat = 0
    @AppStorage(DetailsExtras.moreLikeThisKey) var showMoreLikeThis = true
    @AppStorage(DetailsExtras.personalKey) var showPersonalRows = false
    @State private var width: CGFloat = 0
    @Environment(\.horizontalSizeClass) private var sizeClass

    init(mangaID: Int64) {
        self.mangaID = mangaID
        _model = State(initialValue: MangaDetailsModel(mangaID: mangaID))
    }

    var body: some View {
        let card = palette.card(dark: colorScheme == .dark)
        Group {
            if let manga = model.manga, twoColumns {
                // Wide windows: the header beside the chapter list, each scrolling on its own.
                HStack(spacing: 0) {
                    detailsList {
                        headerSection(manga)
                        moreLikeThisSection(manga)
                    }
                    .frame(width: min(max(width * 0.42, 340), 480))
                    detailsList {
                        chapterSection(card: card)
                        if let manga = model.manga {
                            extrasSection(manga)
                        }
                    }
                }
            } else {
                detailsList {
                    if let manga = model.manga {
                        headerSection(manga)
                        moreLikeThisSection(manga)
                        chapterSection(card: card)
                        extrasSection(manga)
                    } else if model.error == nil {
                        ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
                    } else if let error = model.error {
                        ContentUnavailableView(error, systemImage: "exclamationmark.triangle")
                            .listRowBackground(Color.clear)
                    }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(alignment: .top) {
            // Behind the list, spanning the full width; it follows the header as the list scrolls.
            if let manga = model.manga {
                MangaHeaderBackdrop(
                    url: manga.coverURL,
                    referer: app.referer(sourceID: manga.source),
                    headerTop: headerTop
                )
                .ignoresSafeArea()
            }
        }
        .themedBackground()
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(selecting ? "\(selection.count) selected" : "")
        // The selection actions live in the bottom toolbar, which the tab bar would cover.
        .toolbar(selecting ? .hidden : .automatic, for: .tabBar)
        .refreshable {
            Haptics.play(.press)
            await model.refresh(app: app)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 10) {
                if let removedFrom {
                    UndoSnackbar(message: "Removed from library") {
                        self.removedFrom = nil
                        Task { await model.setFavorite(true, categories: removedFrom, app: app) }
                    } expire: {
                        self.removedFrom = nil
                    }
                }
                TrackerReadPrompt(mangaID: mangaID, readCount: model.chapters.count(where: \.read))
                if !selecting {
                    ContinueFromDeviceBanner(mangaID: mangaID, reloadKey: model.chapters.positionKey)
                    CatchUpBanner(mangaID: mangaID, chapters: model.chapters)
                }
                readButton
            }
            .motionAnimation(Motion.bouncy, value: removedFrom)
        }
        .toolbar { toolbar }
        .sheet(isPresented: $showingCategories, onDismiss: {
            Task { await model.reloadCategories(app: app) }
        }, content: {
            CategoryPicker(
                categories: model.categories,
                selected: model.mangaCategories,
                confirmTitle: model.manga?.favorite == true ? "Save" : "Add"
            ) { chosen in
                Task {
                    if model.manga?.favorite == true {
                        await model.setCategories(chosen, app: app)
                    } else {
                        await model.setFavorite(true, categories: chosen, app: app)
                    }
                }
            }
            .presentationDetents([.medium]).formSheetSizing()
        })
        .sheet(isPresented: $showingTracking, onDismiss: reloadTracks, content: {
            if let manga = model.manga {
                TrackingSheet(manga: manga).presentationDetents([.medium, .large]).formSheetSizing()
            }
        })
        .socialSheet($socialSheet)
        .sheet(item: $recommending) { target in
            NavigationStack { RecommendSheet(item: target.item, kind: target.kind) }
                .presentationDetents([.medium, .large])
        }
        .socialMangaDetails()
        .sheet(isPresented: $showingShareCard) {
            if let manga = model.manga {
                ShareCardSheet(
                    manga: manga,
                    chapters: model.chapters,
                    sourceName: model.sourceName,
                    url: webURL(for: manga)
                )
            }
        }
        .sheet(item: $editing) { source in
            if let manga = model.manga {
                EditMangaSheet(
                    manga: manga,
                    source: source,
                    referer: app.referer(sourceID: manga.source)
                ) { edit, cover in
                    Task { await model.saveEdits(edit, cover: cover, app: app) }
                }
                .formSheetSizing()
            }
        }
        .duplicateDialog(duplicates) { _ in Task { await model.load(app: app) } }
        .sheet(isPresented: $showingChapterOptions) {
            ChapterOptionsSheet(model: model)
                .presentationDetents([.medium]).formSheetSizing()
        }
        .task {
            if model.manga == nil {
                await model.load(app: app)
            }
        }
        .mangaHandoff(model.manga)
        .task(id: model.chapters.count) {
            if let manga = model.manga {
                app.downloads.scan(model.chapters, manga: manga, sourceName: model.sourceName)
            }
        }
    }

    // MARK: Pieces

    /// The header beside the chapters rather than above them: an iPad window wide enough for both.
    private var twoColumns: Bool {
        AdaptiveLayout.isPadRegular(sizeClass) && width >= 760
    }

    private func detailsList(@ViewBuilder content: () -> some View) -> some View {
        List { content() }
            .listStyle(.insetGrouped)
            .listSectionSpacing(.compact)
            // The header carries its own spacing; the list's top inset left a gap under Back.
            .contentMargins(.top, 0, for: .scrollContent)
            .environment(\.defaultMinListRowHeight, 40)
    }

    private func headerSection(_ manga: MangaRecord) -> some View {
        Section {
            MangaHeader(
                manga: manga,
                sourceName: model.sourceName,
                referer: app.referer(sourceID: manga.source),
                categoryNames: model.categoryNames,
                trackedBy: model.trackedBy,
                addToLibrary: addToLibrary,
                removeFromLibrary: removeFromLibrary,
                editCategories: { showingCategories = true },
                openTracking: { showingTracking = true },
                webURL: webURL(for: manga),
                shareImage: { showingShareCard = true }
            )
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.frame(in: .global).minY
            } action: { top in
                headerTop = top
            }
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            ReleaseRhythmRow(manga: manga, chapters: model.chapters)
            SeriesStatsRow(manga: manga, chapters: model.chapters)

            if let error = model.error {
                errorBanner(error, manga: manga)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 8, trailing: 0))
                    .listRowBackground(Color.clear)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if selecting {
            ToolbarItem(placement: .topBarLeading) {
                Button("Done") {
                    withAnimation(.snappy) {
                        selecting = false
                        selection = []
                    }
                }
            }
            ToolbarItem(placement: .bottomBar) {
                HStack {
                    let chosen = model.chapters.filter { selection.contains($0.id ?? -1) }
                    Button("Read", systemImage: "eye") {
                        Haptics.play(.toggle)
                        Task { await model.setRead(
                            chosen,
                            true,
                            app: app,
                            removeDownloads: preferences.removeAfterMarkedAsRead
                        ) }
                    }
                    Spacer()
                    Button("Unread", systemImage: "eye.slash") {
                        Haptics.play(.toggle)
                        Task { await model.setRead(chosen, false, app: app) }
                    }
                    Spacer()
                    Button("Bookmark", systemImage: "bookmark") {
                        Haptics.play(.toggle)
                        Task { await model.setBookmark(chosen, !chosen.allSatisfy(\.bookmark), app: app) }
                    }
                    Spacer()
                    Button("Download", systemImage: "arrow.down.circle") {
                        if let manga = model.manga {
                            app.downloads.enqueue(chosen, manga: manga, app: app)
                        }
                    }
                    Spacer()
                    Button("All", systemImage: "checklist") {
                        selection = Set(model.displayedChapters.compactMap(\.id))
                    }
                }
            }
        } else {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Select chapters", systemImage: "checkmark.circle") {
                        withAnimation(.snappy) { selecting = true }
                    }
                    if model.manga?.favorite == true, !model.categories.isEmpty {
                        Button("Edit categories", systemImage: "folder") { showingCategories = true }
                    }
                    // J2K offers "Edit" for library and local manga.
                    if let manga = model.manga, CustomCovers.canChange(manga) {
                        Button("Edit", systemImage: "pencil") {
                            Task { editing = await model.sourceManga(app: app) }
                        }
                    }
                    SourceSettingsMenuItem(sourceID: model.manga?.source)
                    if let manga = model.manga, manga.favorite {
                        NavigationLink {
                            MigrationSearchView(manga: manga)
                        } label: {
                            Label("Migrate", systemImage: "arrow.left.arrow.right")
                        }
                    }
                    Social.features?.mangaMenu(manga: model.manga, sourceName: model.sourceName) { socialSheet = $0 }
                    if app.account.isSignedIn, let manga = model.manga {
                        Button("Recommend to a friend", systemImage: "paperplane") {
                            recommending = RecommendTarget(item: SharedTitle(manga: manga), kind: "manga")
                        }
                    }
                    Button("Mark all as read", systemImage: "eye") {
                        Task { await model.setRead(
                            model.chapters,
                            true,
                            app: app,
                            removeDownloads: preferences.removeAfterMarkedAsRead
                        ) }
                    }
                    if let manga = model.manga {
                        Menu("Download", systemImage: "arrow.down.circle") {
                            Button("Next chapter") {
                                app.downloads.enqueue(Array(unread.prefix(1)), manga: manga, app: app)
                            }
                            Button("Next 5 chapters") {
                                app.downloads.enqueue(Array(unread.prefix(5)), manga: manga, app: app)
                            }
                            Button("Unread") { app.downloads.enqueue(unread, manga: manga, app: app) }
                            Button("All") { app.downloads.enqueue(model.chapters, manga: manga, app: app) }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("More")
            }
        }
    }

    // MARK: Actions

    /// Unread chapters, oldest first, as J2K's download shortcuts take them.
    private var unread: [ChapterRecord] {
        model.chapters.filter { !$0.read }.sorted { $0.sourceOrder > $1.sourceOrder }
    }

    private func downloadIndicator(_ chapter: ChapterRecord) -> DownloadIndicator {
        switch app.downloads.status(of: chapter) {
        case let .downloading(done, total)?: .downloading(Double(done) / Double(max(total, 1)))
        case .queued?: .queued
        case .failed?: .failed
        case nil: app.downloads.downloaded.contains(chapter.id ?? -1) ? .downloaded : .none
        }
    }

    private func toggleDownload(_ chapter: ChapterRecord) {
        guard let manga = model.manga else { return }
        switch downloadIndicator(chapter) {
        case .downloaded:
            app.downloads.delete([chapter], manga: manga, sourceName: model.sourceName)
        case .queued, .downloading:
            if let item = app.downloads.queue.first(where: { $0.id == chapter.id }) {
                app.downloads.cancel(item)
            }
        case .none, .failed:
            app.downloads.enqueue([chapter], manga: manga, app: app)
        }
    }

    private func tap(_ chapter: ChapterRecord) {
        guard let id = chapter.id else { return }
        if selecting {
            if selection.contains(id) {
                selection.remove(id)
            } else {
                selection.insert(id)
            }
        } else {
            navigate(.reader(mangaID: mangaID, chapterID: id))
        }
    }

    /// J2K's `favoriteManga` tap: add, picking categories if any; warns about a same-title entry.
    private func addToLibrary() {
        guard let manga = model.manga, !manga.favorite else { return }
        removedFrom = nil
        Task {
            await duplicates.run(manga, app: app, preferences: preferences) {
                if model.categories.isEmpty {
                    Task { await model.setFavorite(true, categories: [], app: app) }
                } else {
                    showingCategories = true
                }
            }
        }
    }

    private func reloadTracks() {
        Task { await model.loadTracks(app: app) }
    }

    /// "Remove from library" from the favourite button's menu, with an undo snackbar.
    private func removeFromLibrary() {
        let previous = model.mangaCategories
        Task {
            await model.setFavorite(false, categories: [], app: app)
            removedFrom = previous
        }
    }

    private func webURL(for manga: MangaRecord) -> URL? {
        guard let base = app.source(id: manga.source)?.baseURL else { return nil }
        return URL(string: manga.url.hasPrefix("http") ? manga.url : base + manga.url)
    }
}

// MARK: Chapter list

extension MangaDetailsView {
    /// The chapter list as one card, its header carrying the count and the sort and filter buttons.
    private func chapterSection(card: Color) -> some View {
        let chapters = model.displayedChapters
        let accent = palette.readableAccent(on: card)
        let upNext = selecting ? nil : ChapterList.nextToRead(model.chapters)?.id
        return Section {
            ForEach(chapters) { chapter in
                chapterRow(chapter, card: card, accent: accent, upNext: chapter.id == upNext)
            }
            if chapters.isEmpty, !model.refreshing {
                emptyChapters
                    .listRowBackground(card)
            }
        } header: {
            ChapterSectionHeader(
                total: model.chapters.count,
                shown: chapters.count,
                unread: model.chapters.count(where: { !$0.read }),
                downloaded: model.chapters.count(where: { app.downloads.downloaded.contains($0.id ?? -1) }),
                refreshing: model.refreshing,
                flags: model.flags,
                hiddenScanlators: model.hiddenScanlatorCount,
                card: card,
                setFlags: { flags in Task { await model.setFlags(flags, app: app) } },
                showOptions: { showingChapterOptions = true }
            )
        }
    }

    /// A chapter row's card: tinted while selected, accent bar on the chapter Read opens.
    private func rowBackground(card: Color, selected: Bool, upNext: Bool) -> some View {
        card
            .overlay(selected ? palette.primary.opacity(0.14) : Color.clear)
            .overlay(alignment: .leading) {
                if upNext {
                    Capsule()
                        .fill(palette.primary)
                        .frame(width: 3)
                        .padding(.vertical, 10)
                        .padding(.leading, 5)
                }
            }
    }

    @ViewBuilder
    private var emptyChapters: some View {
        let filtered = model.flags.unreadFilter != .all || model.flags.bookmarkedFilter != .all
        VStack(spacing: 8) {
            Image(systemName: filtered ? "line.3.horizontal.decrease.circle" : "book.closed")
                .font(.title2)
                .foregroundStyle(Color.secondary)
            Text(filtered && !model.chapters.isEmpty ? "No chapters match the filters" : "No chapters")
                .font(.subheadline.weight(.semibold))
            if filtered, !model.chapters.isEmpty {
                Button("Clear filters") {
                    var flags = model.flags
                    flags.unreadFilter = .all
                    flags.bookmarkedFilter = .all
                    Task { await model.setFlags(flags, app: app) }
                }
                .font(.subheadline)
                .buttonStyle(.borderless)
            } else {
                Text("Pull down to check the source again.").font(.footnote).foregroundStyle(Color.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
    }

    private func errorBanner(_ error: String, manga: MangaRecord) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 6) {
                Text(error).font(.footnote).foregroundStyle(Color.primary)
                if let url = webURL(for: manga) {
                    Button("Open in WebView") { navigate(.webView(url)) }
                        .font(.footnote.weight(.semibold))
                        .buttonStyle(.borderless)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private var readButton: some View {
        if !selecting, let next = ChapterList.nextToRead(model.chapters), let id = next.id {
            ReadButton(
                started: ChapterList.hasStarted(model.chapters),
                chapterTitle: ChapterList.title(next, flags: model.flags),
                progress: ChapterRow.progress(next)
            ) {
                navigate(.reader(mangaID: mangaID, chapterID: id))
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func chapterRow(_ chapter: ChapterRecord, card: Color, accent: Color, upNext: Bool) -> some View {
        let selected = selection.contains(chapter.id ?? -1)
        return ChapterRow(
            chapter: chapter,
            title: ChapterList.title(chapter, flags: model.flags),
            selecting: selecting,
            selected: selected,
            download: downloadIndicator(chapter),
            accent: accent,
            downloadTapped: { toggleDownload(chapter) }
        )
        .contentShape(Rectangle())
        .onTapGesture { tap(chapter) }
        .accessibilityAction { tap(chapter) }
        .accessibilityHint(selecting ? "" : "Opens the chapter")
        .accessibilityActions { chapterActions(chapter) }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button(
                chapter.read ? "Unread" : "Read",
                systemImage: chapter.read ? "eye.slash.fill" : "eye.fill"
            ) {
                setRead(chapter)
            }
            .tint(.blue)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(
                chapter.bookmark ? "Unbookmark" : "Bookmark",
                systemImage: chapter.bookmark ? "bookmark.slash.fill" : "bookmark.fill"
            ) {
                setBookmark(chapter)
            }
            .tint(.orange)
        }
        .contextMenu { chapterMenu(chapter) }
        .listRowBackground(rowBackground(card: card, selected: selected, upNext: upNext))
        .listRowSeparatorTint(palette.onSurface.opacity(0.12))
    }

    private func setRead(_ chapter: ChapterRecord) {
        Haptics.play(.toggle)
        Task { await model.setRead([chapter], !chapter.read, app: app) }
    }

    private func setBookmark(_ chapter: ChapterRecord) {
        Haptics.play(.toggle)
        Task { await model.setBookmark([chapter], !chapter.bookmark, app: app) }
    }

    /// The menu's main actions as VoiceOver actions, so they don't hide behind a long press.
    @ViewBuilder
    private func chapterActions(_ chapter: ChapterRecord) -> some View {
        Button(chapter.read ? "Mark as unread" : "Mark as read") { setRead(chapter) }
        Button(chapter.bookmark ? "Remove bookmark" : "Bookmark") { setBookmark(chapter) }
        Button(downloadIndicator(chapter).actionTitle) { toggleDownload(chapter) }
        Button("Mark previous as read") {
            Task { await model.markPreviousRead(chapter, app: app) }
        }
    }

    @ViewBuilder
    private func chapterMenu(_ chapter: ChapterRecord) -> some View {
        Button(chapter.read ? "Mark as unread" : "Mark as read", systemImage: chapter.read ? "eye.slash" : "eye") {
            setRead(chapter)
        }
        Button(
            chapter.bookmark ? "Remove bookmark" : "Bookmark",
            systemImage: chapter.bookmark ? "bookmark.slash" : "bookmark"
        ) {
            setBookmark(chapter)
        }
        Button("Mark previous as read", systemImage: "arrow.down.to.line") {
            Task { await model.markPreviousRead(chapter, app: app) }
        }
        Button(
            downloadIndicator(chapter) == .downloaded ? "Delete download" : "Download",
            systemImage: downloadIndicator(chapter) == .downloaded ? "trash" : "arrow.down.circle"
        ) {
            toggleDownload(chapter)
        }
        if !selecting, let id = chapter.id {
            Divider()
            Button("Select", systemImage: "checkmark.circle") {
                withAnimation(.snappy) {
                    selecting = true
                    selection = [id]
                }
            }
        }
    }
}
