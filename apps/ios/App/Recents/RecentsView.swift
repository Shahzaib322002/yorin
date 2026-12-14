import MangaData
import SwiftUI

/// J2K's Recents tab (`RecentsController`): grouped new chapters / continue reading / new
/// additions, all activity, history and updates, with each manga's chapters folded under one row.
/// Pulling down checks the library for new chapters, as in J2K.
struct RecentsView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.palette) private var palette
    @Environment(\.navigate) private var navigate
    @AppStorage("recents_view_type") private var viewType: RecentsViewType = .grouped
    @AppStorage(RecentsOptionKeys.historyGrouping) private var historyGrouping: RecentsHistoryGrouping = .byDay
    @AppStorage(RecentsOptionKeys.updatesGrouping) private var updatesGrouping: RecentsHistoryGrouping = .byDay
    @AppStorage(RecentsOptionKeys.collapseHistory) private var collapseHistory = true
    @AppStorage(RecentsOptionKeys.collapseUpdates) private var collapseUpdates = true
    @AppStorage(RecentsOptionKeys.showReadInAll) private var showReadInAll = false
    @AppStorage(RecentsOptionKeys.sortFetchedTime) private var sortFetchedTime = false
    @AppStorage(RecentsOptionKeys.showTitleFirst) private var showTitleFirst = true
    @AppStorage(RecentsOptionKeys.showUpdatedTime) private var showUpdatedTime = true
    @AppStorage(RecentsOptionKeys.showDownloads) private var showDownloads: RecentsDownloadButtons = .all
    @AppStorage(RecentsOptionKeys.showRemoveHistory) private var showRemoveHistory = true
    @AppStorage(RecentsOptionKeys.showReadingStats) private var showReadingStats = true
    @AppStorage(RecentsOptionKeys.showToday) private var showToday = true
    @State private var model = RecentsModel()
    @State private var query = ""
    /// Rows whose folded chapters are flipped from the default (J2K's `expandedSectionsMap`).
    @State private var toggled: Set<String> = []
    @State private var showingOptions = false
    @State private var continueOpening = ContinueOnOpening()

    private var options: RecentsLogic.Options {
        RecentsLogic.Options(
            historyGrouping: historyGrouping,
            updatesGrouping: updatesGrouping,
            showRead: showReadInAll,
            sortUpdatesByFetched: sortFetchedTime
        )
    }

    private var rowStyle: RecentRow.Style {
        RecentRow.Style(
            showTitleFirst: showTitleFirst,
            showUpdatedTime: showUpdatedTime,
            downloads: showDownloads,
            removeHistory: showRemoveHistory
        )
    }

    /// J2K's "collapse grouped chapters": history and updates each have their own default.
    private var collapsedByDefault: Bool {
        switch viewType {
        case .history: collapseHistory
        case .updates: collapseUpdates
        case .grouped, .all: true
        }
    }

    var body: some View {
        let sections = RecentsLogic.sections(type: viewType, input: model.input, query: query, options: options)
        List {
            if query.isEmpty {
                ContinueOnSection(opening: continueOpening)
            }

            Picker("View", selection: $viewType) {
                ForEach(RecentsViewType.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            if query.isEmpty, model.activity.hasHistory {
                HabitsHeader(showsPickUpAgain: true, showsToday: showToday)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 6, trailing: 16))
            }

            if showReadingStats, query.isEmpty, model.activity.hasHistory {
                ReadingStatsCard(activity: model.activity, open: { navigate(.stats) }, openRecaps: {
                    navigate(.recaps)
                })
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 8, trailing: 16))
            }

            if query.isEmpty, let period = model.readyRecap {
                RecapReadyCard(period: period) {
                    model.recapSeen()
                    navigate(.recap(period))
                } dismiss: {
                    withAnimation { model.recapSeen() }
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 8, trailing: 16))
            }

            if let progress = app.updater.progress {
                updateProgress(progress)
            }

            ForEach(sections) { section in
                Section {
                    ForEach(section.items) { item in
                        RecentRow(
                            item: item,
                            expanded: toggled.contains(item.id) == collapsedByDefault,
                            style: rowStyle,
                            tracked: model.trackedIDs.contains(item.manga.id ?? -1),
                            sourceName: model.sourceNames[item.manga.source] ?? "",
                            toggle: { toggle(item) },
                            model: model
                        )
                    }
                    footer(for: section)
                } header: {
                    if let title = section.title {
                        Text(title).font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.readableAccent(on: palette.background))
                    }
                }
            }

            if model.loaded, model.hasMore(for: viewType, query: query) {
                // J2K's endless list: while the end is on screen, the next page loads.
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .task(id: "\(viewType.rawValue)-\(model.depth)") {
                        await model.loadMore(type: viewType, app: app)
                    }
            }
        }
        .listStyle(.plain)
        // Rows stretched across a wide iPad window are hard to read; keep them to a column.
        .readableContentWidth()
        .themedBackground()
        .motionAnimation(value: toggled)
        .overlay {
            if model.loaded, sections.isEmpty, !model.hasMore(for: viewType, query: query) {
                ContentUnavailableView(
                    viewType == .updates ? "No recent updates" : "Nothing read recently",
                    systemImage: "clock",
                    description: Text("Chapters you read and new chapters of your library appear here.")
                )
            }
        }
        .searchable(text: $query, prompt: "Search recents")
        .modifier(ContinueOnPresenter(opening: continueOpening))
        .task { await app.continueOn.recompute() }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink {
                    DownloadsView()
                } label: {
                    Image(systemName: app.downloads.queue.isEmpty ? "arrow.down.circle" : "arrow.down.circle.fill")
                }
                .accessibilityLabel("Downloads")
            }
            ToolbarItem(placement: .topBarTrailing) {
                LibraryUpdateMenu()
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingOptions = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .accessibilityLabel("Display options")
            }
        }
        .sheet(isPresented: $showingOptions) {
            RecentsOptionsSheet(startingTab: RecentsOptionsSheet.Tab(viewType)) {
                Task { await model.clearHistory(app: app) }
            }
            .presentationDetents([.medium, .large]).formSheetSizing()
        }
        .onChange(of: collapseHistory) { toggled = [] }
        .onChange(of: collapseUpdates) { toggled = [] }
        #if DEBUG
            .onReceive(NotificationCenter.default.publisher(for: RecapDebugSeed.openNotification)) { _ in
                Task { await model.load(app: app) }
                if let route = RecapDebugSeed.pendingRoute {
                    navigate(route.route)
                }
                RecapDebugSeed.pendingRoute = nil
            }
        #endif
            .refreshable {
                // J2K: pulling Recents down updates the library.
                Haptics.play(.press)
                if !app.updater.isRunning {
                    app.updater.start(app: app, preferences: preferences)
                }
                await model.load(app: app)
            }
            .onChange(of: app.updater.isRunning) { _, running in
                if !running {
                    Task { await model.load(app: app) }
                }
            }
            .onChange(of: app.updater.progress?.done) {
                Task { await model.load(app: app) }
            }
            .task(id: query) {
                // A search runs in the database once typing pauses.
                if model.loaded, query != model.query {
                    try? await Task.sleep(for: .milliseconds(250))
                    guard !Task.isCancelled else { return }
                }
                await model.load(app: app, query: query)
            }
    }

    private func toggle(_ item: RecentItem) {
        if toggled.contains(item.id) {
            toggled.remove(item.id)
        } else {
            toggled.insert(item.id)
        }
    }

    private func updateProgress(_ progress: LibraryUpdater.Progress) -> some View {
        HStack(spacing: 10) {
            ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
            Text("\(progress.done)/\(progress.total)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .numericTransition(progress.done)
            Button("Cancel", systemImage: "xmark.circle.fill") { app.updater.cancel() }
                .labelStyle(.iconOnly)
                .foregroundStyle(.secondary)
                .buttonStyle(.borderless)
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    /// J2K's footers under the grouped view's blocks: "View all updates", "View history".
    @ViewBuilder
    private func footer(for section: RecentSection) -> some View {
        switch section.kind {
        case .newChapters:
            footerButton("View all updates") { viewType = .updates }
        case .continueReading:
            footerButton("View history") { viewType = .history }
        default:
            EmptyView()
        }
    }

    private func footerButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.medium))
                .foregroundStyle(palette.readableAccent(on: palette.background))
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .buttonStyle(.borderless)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }
}

/// One Recents row (J2K's `RecentMangaHolder`): cover, title with library and tracking badges,
/// the chapter (dimmed once read), its status, a download button and the folded chapters.
private struct RecentRow: View {
    /// The display options of J2K's Recents sheet.
    struct Style {
        var showTitleFirst = true
        var showUpdatedTime = true
        var downloads: RecentsDownloadButtons = .all
        var removeHistory = true
    }

    let item: RecentItem
    let expanded: Bool
    let style: Style
    let tracked: Bool
    let sourceName: String
    let toggle: () -> Void
    let model: RecentsModel

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.navigate) private var navigate

    /// J2K shows at most 10 folded chapters: the first and last five around "and N more".
    private static let maxExtra = 10

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            main
            if expanded {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(visibleExtra.enumerated()), id: \.offset) { _, extra in
                        if let extra {
                            subRow(extra)
                        } else {
                            Text("and \(item.extra.count - Self.maxExtra) more")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 6)
                        }
                    }
                }
                .padding(.leading, 60)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 12))
        .swipeActions(edge: .trailing) { trailingActions }
        .swipeActions(edge: .leading) {
            if let chapter = item.chapter {
                Button(chapter.read ? "Unread" : "Read", systemImage: chapter.read ? "eye.slash" : "eye") {
                    Task { await model.setRead([chapter], !chapter.read, app: app) }
                }
                .tint(palette.primary)
            }
        }
        .contextMenu { menu }
    }

    private var main: some View {
        HStack(alignment: .top, spacing: 12) {
            // The cover and texts are one VoiceOver element; the menu's actions are its actions.
            HStack(alignment: .top, spacing: 12) {
                CoverImage(url: item.manga.coverURL, referer: app.referer(sourceID: item.manga.source), cornerRadius: 6)
                    .frame(width: 48, height: 68)
                    .onTapGesture { openManga() }
                VStack(alignment: .leading, spacing: 2) {
                    // J2K's "show title first": the manga title above the chapter, or below it.
                    if style.showTitleFirst || item.chapter == nil {
                        mangaTitle(.subheadline.weight(.semibold))
                        if let chapter = item.chapter {
                            chapterName(chapter).font(.subheadline).adaptiveLineLimit(1)
                        }
                    } else if let chapter = item.chapter {
                        chapterName(chapter).font(.subheadline.weight(.semibold)).adaptiveLineLimit(1)
                        mangaTitle(.subheadline)
                    }
                    Text(RecentsLogic.body(item, expanded: expanded, showUpdatedTime: style.showUpdatedTime))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .adaptiveLineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenLabel)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(item.chapter == nil ? "Opens the series" : "Opens the chapter")
            .accessibilityAction { open(item.chapter) }
            .accessibilityActions { accessibilityActions }
            VStack(spacing: 2) {
                if let chapter = item.chapter, showsDownload(chapter) {
                    DownloadButton(state: indicator(chapter)) { toggleDownload(chapter) }
                        .accessibilityHidden(true)
                }
                if !item.extra.isEmpty {
                    Button(action: toggle) {
                        Image(systemName: "chevron.down")
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                            .foregroundStyle(.secondary)
                            .frame(width: 32, height: 28)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(expanded ? "Show fewer chapters" : "Show more chapters")
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { open(item.chapter) }
    }

    private func mangaTitle(_ font: Font) -> some View {
        HStack(spacing: 4) {
            // J2K's `ChapterUtil.readColor`: the series title dims with its chapter once read.
            Text(item.manga.displayTitle).font(font).adaptiveLineLimit(1)
                .opacity(item.chapter?.read == true ? 0.45 : 1)
            badges
        }
    }

    /// The row as VoiceOver says it: series, chapter with its read state, status line, badges.
    private var spokenLabel: String {
        AccessibilityText.join([
            item.manga.displayTitle,
            item.chapter.map { chapter in
                AccessibilityText.chapter(
                    title: chapter.name,
                    read: chapter.read,
                    bookmarked: chapter.bookmark,
                    download: showsDownload(chapter) ? indicator(chapter) : .none
                )
            },
            RecentsLogic.body(item, expanded: expanded, showUpdatedTime: style.showUpdatedTime),
            item.manga.favorite ? "in library" : nil,
            tracked ? "tracked" : nil,
        ])
    }

    @ViewBuilder
    private var accessibilityActions: some View {
        Button("Open manga") { openManga() }
        if let chapter = item.chapter {
            Button(chapter.read ? "Mark as unread" : "Mark as read") {
                Task { await model.setRead([chapter], !chapter.read, app: app) }
            }
            if showsDownload(chapter) {
                Button(indicator(chapter).actionTitle) { toggleDownload(chapter) }
            }
        }
        if item.kind == .read, style.removeHistory, let chapter = item.lastReadChapter ?? item.chapter {
            Button("Remove from history") {
                Task { await model.removeFromHistory(chapter, app: app) }
            }
        }
    }

    /// J2K's "show download buttons" option; local manga never download.
    private func showsDownload(_ chapter: ChapterRecord) -> Bool {
        guard item.manga.source != LocalSource.sourceID else { return false }
        // Queued and downloading count as downloaded, so their progress stays visible.
        let downloaded = ![.none, .failed].contains(indicator(chapter))
        return style.downloads.shows(read: chapter.read, downloaded: downloaded)
    }

    /// At-a-glance state: in the library, tracked.
    @ViewBuilder
    private var badges: some View {
        if item.manga.favorite {
            Image(systemName: "books.vertical.fill")
                .font(.caption2)
                .foregroundStyle(palette.primary)
                .accessibilityLabel("In library")
        }
        if tracked {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.caption2.weight(.bold))
                .foregroundStyle(palette.primary)
                .accessibilityLabel("Tracked")
        }
    }

    /// J2K's chapter colours: dimmed when read, accent when bookmarked.
    private func chapterName(_ chapter: ChapterRecord) -> some View {
        HStack(spacing: 4) {
            if chapter.bookmark {
                Image(systemName: "bookmark.fill").font(.caption2)
            }
            Text(chapter.name)
        }
        .foregroundStyle(chapter.bookmark ? AnyShapeStyle(palette.primary) : AnyShapeStyle(.primary))
        .opacity(chapter.read ? 0.45 : 1)
    }

    private var visibleExtra: [RecentChapter?] {
        let extra = item.extra
        guard extra.count > Self.maxExtra + 1 else { return extra }
        return Array(extra.prefix(Self.maxExtra / 2)) + [nil] + Array(extra.suffix(Self.maxExtra / 2))
    }

    private func subRow(_ extra: RecentChapter) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                chapterName(extra.chapter).font(.footnote)
                if let subtitle = subtitle(extra) {
                    Text(subtitle).font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if showsDownload(extra.chapter) {
                DownloadButton(state: indicator(extra.chapter)) { toggleDownload(extra.chapter) }
                    .scaleEffect(0.85)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture { open(extra.chapter) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AccessibilityText.chapter(
            title: extra.chapter.name,
            read: extra.chapter.read,
            bookmarked: extra.chapter.bookmark,
            details: [subtitle(extra)].compactMap(\.self),
            download: showsDownload(extra.chapter) ? indicator(extra.chapter) : .none
        ))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open(extra.chapter) }
        .accessibilityAction(named: extra.chapter.read ? "Mark as unread" : "Mark as read") {
            Task { await model.setRead([extra.chapter], !extra.chapter.read, app: app) }
        }
        .contextMenu {
            Button(extra.chapter.read ? "Mark as unread" : "Mark as read", systemImage: "eye") {
                Task { await model.setRead([extra.chapter], !extra.chapter.read, app: app) }
            }
            if extra.lastRead != nil, style.removeHistory {
                Button("Remove from history", systemImage: "trash", role: .destructive) {
                    Task { await model.removeFromHistory(extra.chapter, app: app) }
                }
            }
        }
    }

    private func subtitle(_ extra: RecentChapter) -> String? {
        if let lastRead = extra.lastRead {
            return "Read \(RecentsLogic.timeSpan(lastRead))"
        }
        if let scanlator = extra.chapter.scanlator, !scanlator.isEmpty {
            return scanlator
        }
        return nil
    }

    @ViewBuilder
    private var trailingActions: some View {
        if item.kind == .read, style.removeHistory, let chapter = item.lastReadChapter ?? item.chapter {
            Button("Remove", systemImage: "trash", role: .destructive) {
                Task { await model.removeFromHistory(chapter, app: app) }
            }
        }
        if let chapter = item.chapter, item.manga.source != LocalSource.sourceID {
            Button("Download", systemImage: "arrow.down.circle") { toggleDownload(chapter) }
                .tint(.gray)
        }
    }

    @ViewBuilder
    private var menu: some View {
        Button("Open manga", systemImage: "book") { openManga() }
        if let chapter = item.chapter {
            Button(chapter.read ? "Mark as unread" : "Mark as read", systemImage: "eye") {
                Task { await model.setRead([chapter], !chapter.read, app: app) }
            }
        }
        if !item.extra.isEmpty, item.kind == .update {
            Button("Mark all as read", systemImage: "eye.fill") {
                let chapters = [item.chapter].compactMap(\.self) + item.extra.map(\.chapter)
                Task { await model.setRead(chapters, true, app: app) }
            }
        }
        if item.kind == .read, style.removeHistory {
            Button("Remove all history", systemImage: "trash", role: .destructive) {
                Task { await model.removeAllHistory(of: item.manga, app: app) }
            }
        }
    }

    private func openManga() {
        navigate(.manga(id: item.manga.id ?? 0))
    }

    private func open(_ chapter: ChapterRecord?) {
        guard let chapter, let chapterID = chapter.id else {
            openManga()
            return
        }
        navigate(.reader(mangaID: item.manga.id ?? 0, chapterID: chapterID))
    }

    private func indicator(_ chapter: ChapterRecord) -> DownloadIndicator {
        switch app.downloads.status(of: chapter) {
        case let .downloading(done, total)?: .downloading(Double(done) / Double(max(total, 1)))
        case .queued?: .queued
        case .failed?: .failed
        case nil: app.downloads.downloaded.contains(chapter.id ?? -1) ? .downloaded : .none
        }
    }

    private func toggleDownload(_ chapter: ChapterRecord) {
        switch indicator(chapter) {
        case .downloaded:
            app.downloads.delete([chapter], manga: item.manga, sourceName: sourceName)
        case .queued, .downloading:
            if let queued = app.downloads.queue.first(where: { $0.id == chapter.id }) {
                app.downloads.cancel(queued)
            }
        case .none, .failed:
            app.downloads.enqueue([chapter], manga: item.manga, app: app)
        }
    }
}
