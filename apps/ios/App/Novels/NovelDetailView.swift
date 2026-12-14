// swiftlint:disable large_tuple type_body_length function_body_length file_length
import MangaData
import NovelCore
import SwiftUI

/// A novel's page: cover header, Continue, library status, download, progress, synopsis and genres, then chapters
/// grouped by volume with swipe actions (docs/NOVELS_PLAN.md, "Title page").
struct NovelDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @Environment(\.palette) private var palette
    @State private var headerTop: CGFloat = 0
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var model: NovelDetailModel
    @State private var newestFirst = false
    @State private var query = ""
    @State private var filter = NovelContentsRows.Filter.all
    @State private var collapsed: Set<Double> = []
    @State private var foldedNodes: Set<String> = []
    @State private var newCategory = false
    @State private var categoryName = ""
    @State private var webPage: WebPage?
    @State private var tracking = false
    @State private var findingInSources = false
    @State private var authorSearch: String?
    @State private var bookFiles = false
    @State private var readWhenDone = false
    @State private var catalog = NovelCatalogDetailsModel()
    @State private var matching = false
    @State private var editingCategories = false
    @State private var customizing = false
    private let titleLayout = TitleLayout(.books)
    /// The novel's own page on its site (Share, WebView).
    @State private var pageURL: URL?
    private var reachability = NovelReachability.shared

    init(novelID: Int64) {
        _model = State(initialValue: NovelDetailModel(novelID: novelID))
    }

    /// The downloaded book took this novel's place (docs/NOVELS_PLAN.md, "The book takes the page's place"): the page
    /// shows the book from now on, so Back goes where the novel's page came from.
    private func show(_ bookID: Int64) async {
        query = ""
        collapsed = []
        foldedNodes = []
        catalog = NovelCatalogDetailsModel()
        model = NovelDetailModel(novelID: bookID)
        await model.load(app: app)
    }

    private var wide: Bool {
        sizeClass == .regular
    }

    var body: some View {
        Group {
            if let novel = model.novel {
                ScrollViewReader { proxy in
                    if wide {
                        ScrollView {
                            VStack(spacing: 0) {
                                hero(novel)
                                HStack(alignment: .top, spacing: 28) {
                                    LazyVStack(alignment: .leading, spacing: 0) {
                                        aboutBlock(novel)
                                        if showsContents(novel) {
                                            contentsHeader(proxy: proxy).padding(.top, 16).padding(.bottom, 4)
                                            contentsRows(proxy: proxy)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    VStack(alignment: .leading, spacing: 16) { sideCards(novel) }
                                        .frame(width: 340)
                                }
                                .padding(.horizontal, 24)
                                .padding(.top, 8)
                                .padding(.bottom, 32)
                            }
                        }
                    } else {
                        // As the manga page: an inset grouped list, the header and About on the page background, the
                        // chapters as one card under their header.
                        List {
                            Section {
                                hero(novel)
                                    .listRowInsets(EdgeInsets())
                                    .listRowBackground(Color.clear)
                                    .listRowSeparator(.hidden)
                                aboutBlock(novel)
                                    .listRowInsets(EdgeInsets())
                                    .listRowBackground(Color.clear)
                                    .listRowSeparator(.hidden)
                            }
                            if showsContents(novel) {
                                Section {
                                    contentsRows(proxy: proxy)
                                } header: {
                                    contentsHeader(proxy: proxy)
                                }
                            }
                            Section {
                                sideCards(novel)
                                    .listRowInsets(EdgeInsets())
                                    .listRowBackground(Color.clear)
                                    .listRowSeparator(.hidden)
                            }
                        }
                        .listStyle(.insetGrouped)
                        .listSectionSpacing(.compact)
                        .contentMargins(.top, 0, for: .scrollContent)
                        .environment(\.defaultMinListRowHeight, 40)
                        .scrollContentBackground(.hidden)
                    }
                }
            } else if model.loading {
                VStack(spacing: 0) {
                    skeletonHero
                    Spacer()
                }
            } else {
                ContentUnavailableView("Novel not found", systemImage: "book.closed")
            }
        }
        .background(alignment: .top) {
            // Behind the list, full width; follows the header as the list scrolls (as the manga page).
            if let novel = model.novel {
                NovelHeaderBackdrop(novel: novel, fallbackURL: catalog.details?.coverUrl, headerTop: headerTop)
                    .ignoresSafeArea()
            }
        }
        .themedBackground()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let novel = model.novel {
                TitleTopRight(layout: titleLayout.value, showShare: true, accent: Color.novelsAccentText) {
                    shareLink(novel) { Image(systemName: "square.and.arrow.up") }
                } more: {
                    moreMenu(novel)
                }
            }
        }
        .refreshable { await model.refresh(app: app) }
        .task { await model.load(app: app) }
        .task(id: model.novel?.url) {
            if let novel = model.novel, !model.isLocal, novel.sourceID != NovelIDs.trackerSourceID {
                pageURL = await app.novels.novelPageURL(novel)
            }
        }
        .sheet(isPresented: $editingCategories) { categoriesSheet }
        .titlePageEditor(.books, isPresented: $customizing) {
            model.novel.map { novel in
                TitlePreviewContent(
                    title: novel.title,
                    details: novel.author.map { [("person", $0)] } ?? [],
                    inLibrary: novel.favorite,
                    cover: AnyView(
                        NovelCoverView(novel: novel, cornerRadius: 6, fallbackURL: catalog.details?.coverUrl)
                    )
                )
            }
        }
        .task(id: model.novel?.id) {
            if let novel = model.novel {
                await catalog.load(novel, app: app)
            }
        }
        .sheet(isPresented: $matching) {
            if let novel = model.novel {
                NovelDetailsMatchSheet(novel: novel, model: catalog)
            }
        }
        .onAppear {
            // Back from the reader: its progress is in the database now.
            if !model.loading {
                Task { await model.reload(app.database) }
            }
        }
        .webViewSheet(page: $webPage) { await model.refresh(app: app) }
        .sheet(isPresented: $tracking) {
            NovelTrackingSheet(novelID: model.novelID, title: model.novel?.title ?? "", kind: model.novel?.kind ?? .web)
        }
        .onChange(of: tracking) { _, open in
            if !open {
                Task { await model.reload(app.database) }
            }
        }
        #if DEBUG
        .task {
            if ProcessInfo.processInfo.arguments.contains("-uitest-novels-bookfiles-open") {
                try? await Task.sleep(for: .seconds(1))
                bookFiles = true
            }
            if ProcessInfo.processInfo.arguments.contains("-uitest-novels-tracking") {
                try? await Task.sleep(for: .seconds(1))
                tracking = true
            }
        }
        #endif
        .sheet(isPresented: $bookFiles) {
            if let novel = model.novel {
                NovelBookFilesSheet(novel: novel, readWhenDone: readWhenDone) { book in
                    Task { await show(book) }
                }
            }
        }
        .onChange(of: bookFiles) { _, open in
            if !open {
                readWhenDone = false
                Task { await model.reload(app.database) }
            }
        }
        .sheet(isPresented: $findingInSources) {
            NavigationStack { NovelSearchView(initialQuery: model.novel?.title ?? "") }
        }
        .sheet(item: Binding(get: { authorSearch.map(AuthorQuery.init) }, set: { authorSearch = $0?.text })) { item in
            NavigationStack { NovelSearchView(initialQuery: item.text) }
        }
        .task(id: app.novelTracking.revision) { await model.reload(app.database) }
        .alert("New category", isPresented: $newCategory) {
            TextField("Name", text: $categoryName)
            Button("Add") {
                let name = categoryName
                categoryName = ""
                Task { await model.createCategory(named: name, app: app) }
            }
            Button("Cancel", role: .cancel) { categoryName = "" }
        }
        .alert("Couldn't download", isPresented: Binding(
            get: { model.actionError != nil },
            set: {
                if !$0 {
                    model.actionError = nil
                }
            }
        )) {
            if let check = model.actionCheck {
                Button("Pass the check") { webPage = WebPage(url: check) }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.actionError ?? "")
        }
    }

    private struct AuthorQuery: Identifiable {
        var text: String

        var id: String {
            text
        }
    }

    // MARK: Hero

    private var merged: NovelDetailsPage.Merged? {
        model.novel.map {
            NovelDetailsPage.merge(
                NovelDetailsPage.EntryFields(description: $0.description, genres: $0.genres, coverUrl: $0.coverURL),
                catalog.details
            )
        }
    }

    private var skeletonHero: some View {
        HStack(alignment: .top, spacing: 16) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.primary.opacity(0.08))
                .frame(width: 118, height: 177)
            VStack(alignment: .leading, spacing: 8) {
                Text("Kind placeholder").font(.caption)
                Text("A placeholder title for the book").font(.title2)
                Text("Author placeholder").font(.footnote)
            }
            .redacted(reason: .placeholder)
        }
        .padding(16)
        .accessibilityLabel("Loading")
    }

    private func hero(_ novel: NovelRecord) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            // As the manga header: the cover 118 wide, details beside it (under it at accessibility sizes).
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
            layout {
                NovelCoverView(novel: novel, cornerRadius: 8, fallbackURL: catalog.details?.coverUrl)
                    .frame(width: wide ? 150 : 118)
                    .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
                VStack(alignment: .leading, spacing: 6) {
                    Text(novel.title)
                        .font(.title3.weight(.bold))
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 4)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .contextMenu {
                            Button("Copy title", systemImage: "doc.on.doc") { UIPasteboard.general.string = novel.title
                            }
                        }
                        .accessibilityAddTraits(.isHeader)
                    if let series = catalog.details?.series {
                        Text(NovelDetailsPage.seriesLine(series))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if let author = novel.author, !author.isEmpty {
                        Button {
                            authorSearch = author
                        } label: {
                            Label(author, systemImage: "person")
                                .labelStyle(NovelHeaderLabelStyle())
                                .font(.subheadline)
                                .multilineTextAlignment(.leading)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Search for \(author)")
                    }
                    Label(
                        [state.isBook ? "Book" : novel.kind.label, NovelStatusLabel.text(novel.status)]
                            .compactMap(\.self)
                            .joined(separator: " \u{B7} "),
                        systemImage: "book"
                    )
                    .labelStyle(NovelHeaderLabelStyle())
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    let meta = metaLine(novel)
                    if !meta.isEmpty {
                        Text(meta)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if wide {
                        actions(novel).padding(.top, 6)
                    }
                }
                Spacer(minLength: 0)
            }
            if !wide {
                actions(novel)
            }
            if state.primary == .importAgain {
                Text("This book's file isn't on this device any more. Import it again to read it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if state.reader == .external, let format = state.badge {
                Text("Yorin can't read \(format) files yet. Open it in another app.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let failure = model.failure {
                failureBanner(failure)
            }
        }
        // Compact: the list's section margins give the sides, as on the manga page.
        .padding(.horizontal, wide ? 24 : 0)
        .padding(.top, wide ? 12 : 2)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { headerTop = $0 }
    }

    /// "38% \u{B7} chapter 5 of 14 \u{B7} about 3 h 40 min left".
    private var progressLine: String {
        var parts = [NovelReadingMath.bookStatus(progress: model.progress, minutesLeft: model.minutesLeft)]
        if let current = model.continueChapter, let index = model.chapters.firstIndex(where: { $0.id == current.id }),
           model.chapters.count > 1 {
            parts.insert("chapter \(index + 1) of \(model.chapters.count)", at: min(1, parts.count))
        }
        return parts.joined(separator: " \u{B7} ")
    }

    /// Rating, year, size, format and total time, each only when known.
    private func metaLine(_ novel: NovelRecord) -> String {
        var parts: [String] = []
        if let rating = catalog.details?.rating, rating > 0 {
            var text = "\u{2605} \(String(format: "%.1f", rating))"
            if let count = catalog.details?.ratingCount, count > 0 {
                text += " (\(count.formatted()))"
            }
            parts.append(text)
        }
        if let year = catalog.details?.year {
            parts.append(String(year))
        }
        if let pages = catalog.details?.pages, pages > 0, state.isBook {
            parts.append("\(pages) pages")
        } else if state.chapterList, !model.chapters.isEmpty {
            parts.append("\(model.chapters.count) \(model.chapters.count == 1 ? "chapter" : "chapters")")
        }
        if let badge = state.badge {
            parts.append(badge)
        }
        if state.isBook, let total = model.minutes(total: true), total >= 1 {
            parts.append("about \(NovelContents.minutesLabel(Int(total.rounded())))")
        } else if !state.isBook, !model.chapters.isEmpty, state.chapterList {
            parts.append("~\(Int(model.minutesPerChapter.rounded())) min/ch")
        }
        return parts.joined(separator: " \u{B7} ")
    }

    // MARK: About

    @ViewBuilder
    private func aboutBlock(_ novel: NovelRecord) -> some View {
        if let merged {
            let hasText = !(merged.description ?? "").isEmpty
            if hasText || !merged.genres.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("About")
                        .font(.title3.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                    if let description = merged.description, !description.isEmpty {
                        MangaDescription(text: description)
                    }
                    if !merged.genres.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(merged.genres, id: \.self) { genre in
                                    Text(genre)
                                        .font(.caption)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Color.novelsAccent.opacity(0.14), in: Capsule())
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, wide ? 16 : 4)
                .padding(.bottom, 8)
            }
        }
        statsStrip
    }

    /// Chapters, reading time, rating and year in one strip, each only when known.
    private var statItems: [(String, LocalizedStringKey)] {
        var stats: [(String, LocalizedStringKey)] = []
        if state.chapterList, !model.chapters.isEmpty {
            stats.append((model.chapters.count.formatted(), model.chapters.count == 1 ? "chapter" : "chapters"))
            stats.append(("~\(Int(model.minutesPerChapter.rounded())) min", "per chapter"))
        }
        if let rating = catalog.details?.rating, rating > 0 {
            stats.append(("\u{2605} \(String(format: "%.1f", rating))", "rating"))
        }
        if let year = catalog.details?.year {
            stats.append((String(year), "year"))
        }
        if let first = model.tracks.first, first.score > 0, let tracker = TrackerID(rawValue: first.trackerID) {
            stats.append((
                "\u{2605} \(first.score.formatted(.number.precision(.fractionLength(0 ... 1))))",
                LocalizedStringKey(tracker.name)
            ))
        }
        return stats
    }

    @ViewBuilder
    private var statsStrip: some View {
        let stats = statItems
        if !stats.isEmpty {
            HStack(spacing: 0) {
                ForEach(Array(stats.prefix(4).enumerated()), id: \.offset) { _, stat in
                    VStack(spacing: 2) {
                        Text(stat.0).font(.subheadline.weight(.bold).monospacedDigit())
                        Text(stat.1).font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.vertical, 12)
            .background(
                palette.card(dark: colorScheme == .dark),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .padding(.top, 10)
        }
    }

    // MARK: Side cards (Details, Your reading, Source)

    @ViewBuilder
    private func sideCards(_ novel: NovelRecord) -> some View {
        card {
            NovelDetailsBlock(
                model: catalog,
                onFind: { matching = true },
                onRetry: { Task { await catalog.retry(novel, app: app) } }
            )
        }
        if model.hasStarted || !model.annotations.isEmpty || model.chapters.contains(where: \.bookmark) {
            card { yourReading }
        }
        card { sourceCard(novel) }
    }

    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                palette.card(dark: colorScheme == .dark),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
    }

    private var yourReading: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your reading").font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
            if let date = model.lastReadDate {
                readingRow("Last read", date.formatted(.relative(presentation: .named)))
            }
            readingRow("Read", "\(model.chapters.filter(\.read).count) of \(model.chapters.count)")
            readingButton("Bookmarks", model.bookmarkCount, tab: .bookmarks)
            readingButton("Highlights", model.highlightCount, tab: .highlights)
        }
    }

    private func readingRow(_ label: LocalizedStringKey, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).font(.subheadline).foregroundStyle(Color.novelsMuted)
            Spacer(minLength: 8)
            Text(value).font(.subheadline.monospacedDigit()).multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func readingButton(_ label: LocalizedStringKey, _ count: Int, tab: NovelReaderSheetTab) -> some View {
        if count > 0, let chapter = model.continueChapter, let id = chapter.id {
            Button {
                NovelReaderLaunch.sheet = tab
                navigate(.novelReader(novelID: model.novelID, chapterID: id))
            } label: {
                HStack {
                    Text(label).font(.subheadline).foregroundStyle(Color.novelsMuted)
                    Spacer(minLength: 8)
                    Text("\(count)").font(.subheadline.monospacedDigit())
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Color.novelsMuted)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            readingRow(label, "\(count)")
        }
    }

    private func sourceCard(_ novel: NovelRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Source").font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
            Text(app.novels.sourceName(id: novel.sourceID) + (state.badge.map { " \u{B7} " + $0 } ?? ""))
                .font(.subheadline)
            if model.isLocal, state.isBook {
                Text("Stored on this device.").font(.footnote).foregroundStyle(Color.novelsMuted)
            }
            if !model.isLocal, novel.sourceID != NovelIDs.trackerSourceID, !state.isBook {
                Button {
                    openNovelPage(novel)
                } label: {
                    Label("Open in web view", systemImage: "safari")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44, alignment: .leading)
                }
            }
        }
    }

    /// What the page offers: from the entry's file and chapters only (`NovelPageState`), never its kind tag.
    private var state: NovelPageState {
        model.pageState ?? NovelPageState.of(NovelPageInput(
            url: "",
            fileFormat: nil,
            hasBookFiles: false,
            chapterCount: 0,
            fileMissing: false
        ))
    }

    private func actions(_ novel: NovelRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if state.primary == .openExternal, let file = NovelFiles.bookFile(for: novel) {
                openInAnotherApp(file)
            } else {
                primaryButton
            }
            if model.progress > 0 || model.hasStarted {
                HStack(spacing: 10) {
                    NovelProgressBar(value: model.progress, height: 4, track: .primary.opacity(0.15))
                    Text(progressLine)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            TitleActionBar(layout: titleLayout.value, available: barAvailable(novel)) { action in
                switch action {
                case .library: AnyView(libraryMenu(novel))
                case .tracking: AnyView(trackingCard(novel))
                case .webView where canOpenWebPage(novel): AnyView(webViewCard(novel))
                case .share: AnyView(shareCard(novel))
                case .download where canDownload:
                    AnyView(Menu { downloadButtons } label: {
                        ActionLabel(title: "Download", filled: false, accent: Self.accent) {
                            Image(systemName: "arrow.down.circle").font(.title3)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Download"))
                default: nil
                }
            }
        }
        .frame(maxWidth: wide ? 520 : .infinity)
    }

    /// The novel's own page on its site (the plugin's `resolveUrl(path, true)`), not the source's home page.
    private static let accent: (fill: Color, onFill: Color, text: Color)? = (
        Color.novelsAccent,
        Color.novelsOnAccent,
        Color.novelsAccentText
    )

    private func openNovelPage(_ novel: NovelRecord) {
        Task {
            if let url = await app.novels.novelPageURL(novel) {
                webPage = WebPage(url: url)
            }
        }
    }

    private func webViewCard(_ novel: NovelRecord) -> some View {
        Button {
            openNovelPage(novel)
        } label: {
            ActionLabel(title: "WebView", filled: false, accent: Self.accent) {
                Image(systemName: "globe").font(.title3)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open the novel's page in a web view")
        .accessibilityIdentifier("novel-webview-button")
    }

    private func shareCard(_ novel: NovelRecord) -> some View {
        shareLink(novel) {
            ActionLabel(title: "Share", filled: false, accent: Self.accent) {
                Image(systemName: "square.and.arrow.up").font(.title3)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(pageURL == nil ? "Share" : "Share the novel's link")
    }

    /// Shares the novel's page when it has one, else its title.
    @ViewBuilder
    private func shareLink(_ novel: NovelRecord, @ViewBuilder label: () -> some View) -> some View {
        if let url = pageURL {
            ShareLink(item: url, label: label)
        } else {
            ShareLink(item: novel.title, label: label)
        }
    }

    private func canOpenWebPage(_ novel: NovelRecord) -> Bool {
        !model.isLocal && novel.sourceID != NovelIDs.trackerSourceID && !state.isBook
    }

    /// The manga page's tracking button: the tracker's logo once tracked, the same sheet either way.
    private func trackingCard(_ novel: NovelRecord) -> some View {
        let trackedBy = model.trackedBy
        return Button {
            tracking = true
        } label: {
            ActionLabel(
                title: trackedBy.isEmpty ? "Tracking" : "Tracked",
                filled: !trackedBy.isEmpty,
                accent: Self.accent
            ) {
                if let tracker = trackedBy.first {
                    TrackerLogo(tracker: tracker, size: 24)
                } else {
                    Image(systemName: "arrow.triangle.2.circlepath").font(.title3)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(trackedBy
            .isEmpty ? "Tracking" : "Tracked on \(trackedBy.map(\.name).joined(separator: ", "))")
        .accessibilityIdentifier("novel-track-button")
    }

    private func openInAnotherApp(_ file: URL) -> some View {
        Button {
            OpenInAnotherApp.open(file)
        } label: {
            Label("Open in another app", systemImage: "arrow.up.forward.app")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Color.novelsAccent, in: Capsule())
                .foregroundStyle(Color.novelsOnAccent)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("novel-primary-button")
    }

    private var primaryButton: some View {
        Button {
            switch state.primary {
            case .bookFiles:
                readWhenDone = true
                bookFiles = true
            case .readChapters, .openEpub, .openPdf:
                let target = model.finished && state.primary != .openPdf ? model.chapters.first : model.continueChapter
                if let id = target?.id {
                    navigate(.novelReader(novelID: model.novelID, chapterID: id))
                }
            case .openExternal, .importAgain, .none:
                break
            }
        } label: {
            Label(primaryTitle, systemImage: primaryIcon)
                .font(.headline.weight(.bold))
                .lineLimit(1)
                .padding(.horizontal, wide ? 22 : 0)
                .frame(maxWidth: wide ? nil : .infinity, minHeight: 54)
                .background(Color.novelsAccent, in: Capsule())
                .foregroundStyle(Color.novelsOnAccent)
        }
        .buttonStyle(.plain)
        .disabled(!primaryEnabled)
        .accessibilityIdentifier("novel-primary-button")
    }

    private var primaryEnabled: Bool {
        switch state.primary {
        case .bookFiles: true
        case .readChapters, .openEpub, .openPdf: model.continueChapter != nil
        case .openExternal, .importAgain, .none: false
        }
    }

    private var primaryIcon: String {
        if state.primary == .bookFiles {
            return "arrow.down.book.fill"
        }
        return model.finished && state.primary != .openPdf ? "arrow.counterclockwise" : "play.fill"
    }

    private var primaryTitle: String {
        switch state.primary {
        case .bookFiles: return "Download & read"
        case .importAgain: return "File missing"
        case .openExternal: return "Open in another app"
        case .none: return "No chapters"
        case .openEpub, .openPdf, .readChapters:
            guard let chapter = model.continueChapter else { return "No chapters" }
            if model.finished, state.primary != .openPdf {
                return "Read again"
            }
            guard model.hasStarted else { return "Start reading" }
            let label = state.primary == .readChapters
                ? (chapter.number < 0 ? chapter.name : "Chapter \(Self.numberText(chapter.number))")
                : chapter.name
            return "Continue \u{B7} \(label)"
        }
    }

    private static func numberText(_ number: Double) -> String {
        number == number.rounded() ? String(Int(number)) : String(number)
    }

    private func libraryMenu(_ novel: NovelRecord) -> some View {
        Menu {
            Button(
                novel.favorite ? "Remove from library" : "Add to library",
                systemImage: novel.favorite ? "bookmark.slash" : "bookmark"
            ) {
                Task { await model.setFavorite(!novel.favorite, app: app) }
            }
            if !model.categories.isEmpty {
                Section("Categories") {
                    ForEach(model.categories) { category in
                        Button {
                            Task { await model.toggleCategory(category, app: app) }
                        } label: {
                            if let id = category.id, model.categoryIDs.contains(id) {
                                Label(category.name, systemImage: "checkmark")
                            } else {
                                Text(category.name)
                            }
                        }
                    }
                }
            }
            Button("New category…", systemImage: "plus") { newCategory = true }
        } label: {
            ActionLabel(title: libraryLabel(novel), filled: novel.favorite, accent: Self.accent) {
                Image(systemName: novel.favorite ? "heart.fill" : "heart").font(.title3)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Library, \(libraryLabel(novel))")
    }

    /// "Edit categories": tick the categories the novel is in, or add one.
    private var categoriesSheet: some View {
        NavigationStack {
            List {
                ForEach(model.categories) { category in
                    Button {
                        Task { await model.toggleCategory(category, app: app) }
                    } label: {
                        HStack {
                            Text(category.name).foregroundStyle(.primary)
                            Spacer()
                            if let id = category.id, model.categoryIDs.contains(id) {
                                Image(systemName: "checkmark").foregroundStyle(Color.novelsAccent)
                            }
                        }
                        .frame(minHeight: 44)
                    }
                }
                Button("New category\u{2026}", systemImage: "plus") {
                    editingCategories = false
                    newCategory = true
                }
                .frame(minHeight: 44)
            }
            .navigationTitle("Categories")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { editingCategories = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func libraryLabel(_ novel: NovelRecord) -> String {
        guard novel.favorite else { return "Add to library" }
        let names = model.categories.filter { model.categoryIDs.contains($0.id ?? -1) }.map(\.name)
        return names.first ?? "In library"
    }

    /// Whether the chapters can be downloaded: a web novel with its list.
    private var canDownload: Bool {
        state.chapterList && state.entry == .web && !model.isLocal && !model.chapters.isEmpty
    }

    /// Download actions, for the More menu and the bar's Download button.
    @ViewBuilder
    private var downloadButtons: some View {
        if canDownload {
            let unread = model.chapters.filter { !$0.read && !$0.downloaded }
            Button("Download next 5 unread", systemImage: "arrow.down.circle") {
                Task { await model.download(Array(unread.prefix(5)), app: app) }
            }
            .disabled(unread.isEmpty)
            Button("Download all unread", systemImage: "arrow.down.circle.fill") {
                Task { await model.download(unread, app: app) }
            }
            .disabled(unread.isEmpty)
            Button("Remove downloads", systemImage: "trash", role: .destructive) {
                Task { await model.removeDownloads(model.chapters, app: app) }
            }
            .disabled(!model.chapters.contains { $0.downloaded })
        }
    }

    /// The top bar's "More": the page's less common actions, as the layout arranges them.
    private func moreMenu(_ novel: NovelRecord) -> some View {
        Menu {
            TitleMenu(
                layout: titleLayout.value,
                entries: menuEntries(novel),
                inBar: titleLayout.value.shownButtons(available: barAvailable(novel)),
                actions: barActionEntries(novel),
                customize: { customizing = true }
            )
        } label: {
            Label("More", systemImage: "ellipsis.circle")
        }
        .accessibilityIdentifier("novel-more-menu")
    }

    /// The bar actions this book can show: WebView needs a web page, Download its chapter list.
    private func barAvailable(_ novel: NovelRecord) -> Set<TitleAction> {
        var available = Set(TitleAction.available(for: .books))
        if !canOpenWebPage(novel) { available.remove(.webView) }
        if !canDownload { available.remove(.download) }
        return available
    }

    /// The ⋯ menu's version of the bar-only actions, for the ones the bar doesn't show.
    private func barActionEntries(_ novel: NovelRecord) -> [TitleAction: AnyView] {
        var actions: [TitleAction: AnyView] = [:]
        actions[.library] = AnyView(Button(
            novel.favorite ? "Remove from library" : "Add to library",
            systemImage: novel.favorite ? "bookmark.slash" : "bookmark"
        ) {
            Task { await model.setFavorite(!novel.favorite, app: app) }
        })
        actions[.tracking] = AnyView(Button("Tracking", systemImage: "arrow.triangle.2.circlepath") {
            tracking = true
        })
        actions[.share] = AnyView(shareLink(novel) { Label("Share", systemImage: "square.and.arrow.up") })
        return actions
    }

    private func menuEntries(_ novel: NovelRecord) -> [TitleMenuEntry] {
        var entries: [TitleMenuEntry] = []
        if canOpenWebPage(novel) {
            entries.append(TitleMenuEntry("webView") {
                Button("Open in WebView", systemImage: "globe") { openNovelPage(novel) }
            })
        }
        if !model.isLocal {
            entries.append(TitleMenuEntry("searchElsewhere") {
                Button("Search elsewhere", systemImage: "magnifyingglass") { findingInSources = true }
            })
        }
        entries.append(TitleMenuEntry("details") {
            Button(catalog.isLinked ? "Change match\u{2026}" : "Find details\u{2026}", systemImage: "link") {
                matching = true
            }
            if catalog.isLinked {
                Button("Unlink details", systemImage: "xmark.circle", role: .destructive) {
                    Task { await catalog.unlink(novel, app: app) }
                }
            }
        })
        entries.append(TitleMenuEntry("editCategories") {
            Button("Edit categories", systemImage: "folder") { editingCategories = true }
        })
        if canDownload {
            entries.append(TitleMenuEntry("download") { downloadButtons })
        }
        if canOpenWebPage(novel) {
            entries.append(TitleMenuEntry("sourceTools") {
                if state.updates {
                    Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.refresh(app: app) } }
                }
                if state.bookFilesAction {
                    Button("Download book", systemImage: "books.vertical") { bookFiles = true }
                }
                Picker("Kind", selection: Binding {
                    novel.kind
                } set: { kind in
                    Task { await model.setKind(kind, app: app) }
                }) {
                    Text("Web novel").tag(NovelKind.web)
                    Text("Light novel").tag(NovelKind.light)
                }
            })
        }
        entries.append(TitleMenuEntry("markRead") {
            Button("Mark all as read", systemImage: "checkmark.circle") {
                Task { await model.setRead(model.chapters.compactMap(\.id), true, app: app) }
            }
            Button("Mark all as unread", systemImage: "circle") {
                Task { await model.setRead(model.chapters.compactMap(\.id), false, app: app) }
            }
        })
        return entries
    }

    private func failureBanner(_ failure: NovelFailure) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(failure.message, systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(Color.novelsMuted)
            HStack {
                Button("Retry") { Task { await model.refresh(app: app) } }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
                if let url = failure.challenge {
                    Button("Open in web view") { webPage = WebPage(url: url) }
                        .buttonStyle(.bordered)
                        .frame(minHeight: 44)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: Contents

    private var offline: Bool {
        !reachability.isOnline && !model.isLocal
    }

    /// The rows the Contents section lists: an EPUB's table of contents or a web novel's chapters.
    private var rows: [NovelContentsRow] {
        switch state.contents {
        case .toc:
            NovelContentsRows.book(
                tree: model.contentsTree,
                folded: foldedNodes,
                query: query,
                wordsPerMinute: NovelPace.wordsPerMinute
            )
        case .chapters:
            NovelContentsRows.web(
                chapters: offline ? model.chapters.filter(\.downloaded) : model.chapters,
                folded: collapsed,
                query: query,
                newestFirst: newestFirst,
                filter: filter
            )
        case .outline:
            NovelContentsRows.outline(model.outline, query: query, currentPage: model.pdfSavedPage)
        case .none:
            []
        }
    }

    /// The row of the chapter Continue opens.
    private func currentRowID(in rows: [NovelContentsRow]) -> String? {
        guard let id = model.continueChapter?.id, model.hasStarted else { return nil }
        if state.contents == .outline {
            return rows.first { $0.readState == .current }?.id
        }
        return state.contents == .toc ? NovelContents.node(for: id, in: model.contentsTree)?.id : "c\(id)"
    }

    private var contentsSummary: String {
        if state.contents == .outline {
            return "\(model.outline.count) \(model.outline.count == 1 ? "section" : "sections")"
        }
        var parts = ["\(model.chapters.count) \(model.chapters.count == 1 ? "chapter" : "chapters")"]
        if state.contents == .toc, let total = model.minutes(total: true), total >= 1 {
            parts.append(NovelContents.minutesLabel(Int(total.rounded())))
        }
        return parts.joined(separator: " \u{B7} ")
    }

    private func showsContents(_ novel: NovelRecord) -> Bool {
        (state.chapterList || (state.contents == .outline && !model.outline.isEmpty)) && state.contents != .none
    }

    /// The field above the list: filters the rows below it by title.
    private var contentsSearch: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search contents", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .frame(minHeight: 36)
        .padding(.horizontal, 10)
        .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityIdentifier("novel-contents-search")
    }

    @ViewBuilder
    private func contentsRows(proxy _: ScrollViewProxy) -> some View {
        let shown = rows
        let current = currentRowID(in: shown)
        let byID = NovelContinue.byID(model.chapters)
        let card = palette.card(dark: colorScheme == .dark)
        contentsSearch
            .listRowBackground(card)
            .listRowSeparator(.hidden)
            .padding(.vertical, wide ? 8 : 0)
        if model.chapters.isEmpty {
            if model.refreshing || model.loading {
                ForEach(0 ..< 6, id: \.self) { _ in
                    Text("Chapter title placeholder").redacted(reason: .placeholder)
                        .frame(minHeight: 44, alignment: .leading)
                        .listRowBackground(card)
                }
            } else if model.failure == nil {
                Text(state.contents == .toc ? "No contents in this book" : "This novel has no chapters yet.")
                    .foregroundStyle(Color.novelsMuted)
                    .listRowBackground(card)
            }
        } else if shown.isEmpty {
            Text(offline ? "No chapters are downloaded." : "No chapters match.")
                .foregroundStyle(Color.novelsMuted)
                .listRowBackground(card)
                .padding(.vertical, wide ? 12 : 0)
        }
        ForEach(shown) { row in
            contentsRow(row, isCurrent: row.id == current, record: row.chapterID.flatMap { byID[$0] })
        }
    }

    private func contentsHeader(proxy: ScrollViewProxy) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(offline ? "Offline: downloaded chapters" : "Contents")
                    .font(.title3.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                if !model.chapters.isEmpty {
                    Text(contentsSummary).font(.caption).foregroundStyle(Color.novelsMuted)
                }
            }
            Spacer(minLength: 8)
            if let current = currentRowID(in: state.contents == .outline ? rows : []) {
                Button {
                    Motion.animate { proxy.scrollTo(current, anchor: .center) }
                } label: {
                    Label("Current", systemImage: "scope")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .accessibilityLabel("Jump to the current chapter")
            }
            if state.contents == .chapters {
                Menu {
                    Picker("Sort", selection: $newestFirst) {
                        Text("Oldest first").tag(false)
                        Text("Newest first").tag(true)
                    }
                    Picker("Show", selection: $filter) {
                        Text("All").tag(NovelContentsRows.Filter.all)
                        Text("Unread").tag(NovelContentsRows.Filter.unread)
                        Text("Downloaded").tag(NovelContentsRows.Filter.downloaded)
                    }
                } label: {
                    Image(systemName: filter == .all ? "line.3.horizontal.decrease.circle"
                        : "line.3.horizontal.decrease.circle.fill")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Sort and filter, \(newestFirst ? "newest first" : "oldest first")")
            }
        }
        .foregroundStyle(.primary)
        .textCase(nil)
        .padding(.bottom, 4)
    }

    private func toggleFold(_ row: NovelContentsRow) {
        Motion.animate {
            if let volume = NovelContentsRows.volumeKey(of: row) {
                if collapsed.contains(volume) {
                    collapsed.remove(volume)
                } else {
                    collapsed.insert(volume)
                }
            } else if foldedNodes.contains(row.id) {
                foldedNodes.remove(row.id)
            } else {
                foldedNodes.insert(row.id)
            }
        }
    }

    private func contentsRow(_ row: NovelContentsRow, isCurrent: Bool, record: NovelChapterRecord?) -> some View {
        Button {
            if let page = row.page, let id = model.chapters.first?.id {
                NovelPDFJump.set(novelID: model.novelID, page: page)
                navigate(.novelReader(novelID: model.novelID, chapterID: id))
            } else if let id = row.chapterID {
                navigate(.novelReader(novelID: model.novelID, chapterID: id))
            } else if row.foldable {
                toggleFold(row)
            }
        } label: {
            NovelContentsRowView(row: row, isCurrent: isCurrent) { toggleFold(row) }
        }
        .buttonStyle(.plain)
        .listRowBackground(palette.card(dark: colorScheme == .dark))
        .listRowSeparatorTint(palette.onSurface.opacity(0.12))
        .overlay(alignment: .bottom) {
            if wide {
                Divider()
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if let record, let id = record.id {
                Button {
                    Task { await model.setRead([id], !record.read, app: app) }
                } label: {
                    Label(record.read ? "Unread" : "Read", systemImage: record.read ? "circle" : "checkmark.circle")
                }
                .tint(.blue)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            rowActions(record)
        }
        .contextMenu {
            if let record, let id = record.id {
                Button(
                    record.read ? "Mark as unread" : "Mark as read",
                    systemImage: record.read ? "circle" : "checkmark.circle"
                ) {
                    Task { await model.setRead([id], !record.read, app: app) }
                }
                rowActions(record)
            }
        }
    }

    @ViewBuilder
    private func rowActions(_ record: NovelChapterRecord?) -> some View {
        if let record, let id = record.id {
            Button {
                Task { await model.setBookmark([id], !record.bookmark, app: app) }
            } label: {
                Label(
                    record.bookmark ? "Unbookmark" : "Bookmark",
                    systemImage: record.bookmark ? "bookmark.slash" : "bookmark"
                )
            }
            .tint(.orange)
            if !model.isLocal {
                Button {
                    Task {
                        if record.downloaded {
                            await model.removeDownloads([record], app: app)
                        } else {
                            await model.download([record], app: app)
                        }
                    }
                } label: {
                    Label(
                        record.downloaded ? "Remove download" : "Download",
                        systemImage: record.downloaded ? "trash" : "arrow.down.circle"
                    )
                }
                .tint(record.downloaded ? .red : .green)
            }
        }
    }
}

/// Header detail rows, as the manga header's: a narrow icon column so the texts line up.
private struct NovelHeaderLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            configuration.icon.frame(width: 18)
            configuration.title
        }
    }
}

// swiftlint:enable type_body_length function_body_length file_length
