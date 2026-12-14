import MangaData
import Observation
import SwiftUI

/// What the download manager shows: the downloaded manga on disk, matched to the library.
@MainActor
@Observable
final class DownloadsModel {
    enum Sort: String, CaseIterable, Identifiable {
        case size, title, chapters

        var id: Self {
            self
        }

        var title: String {
            switch self {
            case .size: "Size"
            case .title: "Title"
            case .chapters: "Chapters"
            }
        }
    }

    private(set) var items: [DownloadedManga] = []
    private(set) var loaded = false
    /// Novels with chapters saved for offline reading, and those chapters.
    private(set) var novels: [DownloadedNovel] = []

    func loadNovels(app: AppModel) async {
        guard MediaModeStore.shared.novelsEnabled else {
            novels = []
            return
        }
        var found: [DownloadedNovel] = []
        for id in await (try? app.database.novelIDsWithDownloads()) ?? [] {
            guard let novel = try? await app.database.novel(id: id) else { continue }
            let chapters = await ((try? app.database.novelChapters(novelID: id)) ?? []).filter(\.downloaded)
            found.append(DownloadedNovel(novel: novel, chapters: chapters))
        }
        novels = found.sorted { $0.novel.title.localizedStandardCompare($1.novel.title) == .orderedAscending }
    }

    func deleteDownloads(of item: DownloadedNovel, app: AppModel) async {
        let loader = NovelContentLoader(hub: app.novels)
        for chapter in item.chapters {
            if let id = chapter.id {
                try? await loader.removeDownload(novelID: item.id, chapterID: id)
            }
        }
        await loadNovels(app: app)
    }

    func load(app: AppModel) async {
        let root = DownloadPaths.root()
        let folders = await Task.detached { DownloadedLibrary.scan(root: root) }.value
        // Library manga first, then recently read and queued ones: downloads can come from
        // anywhere, and the library's copy wins over same-named manga.
        let library = await (try? app.database.library().map(\.manga)) ?? []
        let history = await (try? app.database.recentHistory(limit: 500).map(\.manga)) ?? []
        var seen: Set<Int64> = []
        var names: [Int64: String] = [:]
        var candidates: [(manga: MangaRecord, sourceName: String)] = []
        for manga in library + history + app.downloads.queue.map(\.manga) {
            guard let id = manga.id, seen.insert(id).inserted else { continue }
            if names[manga.source] == nil {
                names[manga.source] = await app.sourceName(id: manga.source)
            }
            candidates.append((manga, names[manga.source] ?? ""))
        }
        let matched = DownloadedLibrary.match(folders, candidates: candidates, chapters: [:])
        let chapters = await (try? app.database.chapters(mangaIDs: matched.compactMap { $0.manga?.id })) ?? [:]
        items = DownloadedLibrary.match(folders, candidates: candidates, chapters: chapters)
        loaded = true
    }

    func sorted(by sort: Sort) -> [DownloadedManga] {
        switch sort {
        case .size: items.sorted { $0.size > $1.size }
        case .title: items.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .chapters: items.sorted { $0.chapters.count > $1.chapters.count }
        }
    }

    var totalSize: Int64 {
        items.reduce(0) { $0 + $1.size }
    }

    var totalChapters: Int {
        items.reduce(0) { $0 + $1.chapters.count }
    }

    /// Deletes a manga's whole download folder.
    func delete(_ item: DownloadedManga, app: AppModel) {
        try? FileManager.default.removeItem(at: item.url)
        forget(item.chapters, of: item, app: app)
        items.removeAll { $0.id == item.id }
    }

    /// Deletes some chapters of a manga; the manga's folder goes too once it is empty.
    func delete(_ chapters: [DownloadedChapter], of item: DownloadedManga, app: AppModel) {
        for chapter in chapters {
            try? FileManager.default.removeItem(at: chapter.url)
        }
        forget(chapters, of: item, app: app)
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        let removed = Set(chapters.map(\.id))
        items[index].chapters.removeAll { removed.contains($0.id) }
        if items[index].chapters.isEmpty {
            try? FileManager.default.removeItem(at: item.url)
            items.remove(at: index)
        }
    }

    /// Tells the download manager, so chapter lists and library badges update.
    private func forget(_ chapters: [DownloadedChapter], of item: DownloadedManga, app: AppModel) {
        guard let manga = item.manga, let sourceName = item.sourceName else { return }
        app.downloads.delete(chapters.compactMap(\.record), manga: manga, sourceName: sourceName)
    }
}

/// A novel with downloaded chapters.
struct DownloadedNovel: Identifiable {
    let novel: NovelRecord
    let chapters: [NovelChapterRecord]

    var id: Int64 {
        novel.id ?? 0
    }
}

/// The download manager: the active queue on top, then everything downloaded grouped by manga,
/// with covers, sizes and chapter counts. Swipe to delete or cancel.
struct DownloadsView: View {
    @Environment(AppModel.self) private var app
    @State private var model = DownloadsModel()
    @State private var deleting: DownloadedManga?
    @State private var deletingNovel: DownloadedNovel?
    @AppStorage("downloads_sort") private var sort: DownloadsModel.Sort = .size

    var body: some View {
        let queue = app.downloads.queue
        List {
            if model.loaded, !model.items.isEmpty || !queue.isEmpty || !model.novels.isEmpty {
                Section {
                    DownloadsSummary(series: model.items.count, chapters: model.totalChapters, size: model.totalSize)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
            if !queue.isEmpty {
                DownloadQueueSection(queue: queue)
            }
            if !model.novels.isEmpty {
                Section {
                    ForEach(model.novels) { item in
                        NavigationLink(value: Route.novel(id: item.id)) {
                            HStack(spacing: 12) {
                                NovelCoverView(novel: item.novel, cornerRadius: 4).frame(width: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.novel.title).font(.body.weight(.medium)).lineLimit(2)
                                    Text("\(item.chapters.count) chapter\(item.chapters.count == 1 ? "" : "s")")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .frame(minHeight: 44)
                            .accessibilityElement(children: .combine)
                        }
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) { deletingNovel = item }
                        }
                        .accessibilityAction(named: "Delete downloads") { deletingNovel = item }
                    }
                } header: {
                    Text("Books")
                }
                .themedRows()
            }
            if !model.items.isEmpty {
                Section {
                    ForEach(model.sorted(by: sort)) { item in
                        NavigationLink {
                            DownloadedMangaView(itemID: item.id, model: model)
                        } label: {
                            DownloadedMangaRow(item: item)
                        }
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) { deleting = item }
                        }
                        .accessibilityAction(named: "Delete downloads") { deleting = item }
                        .contextMenu {
                            if let id = item.manga?.id {
                                NavigationLink(value: Route.manga(id: id)) {
                                    Label("Open series", systemImage: "book")
                                }
                            }
                            Button("Delete downloads", systemImage: "trash", role: .destructive) { deleting = item }
                        }
                    }
                } header: {
                    Text("Downloaded")
                }
                .themedRows()
            }
        }
        .listStyle(.insetGrouped)
        .themedBackground()
        .overlay {
            if model.loaded, model.items.isEmpty, queue.isEmpty, model.novels.isEmpty {
                ContentUnavailableView(
                    "No downloads",
                    systemImage: "arrow.down.circle",
                    description: Text("Chapters you download from a series' page appear here.")
                )
            } else if !model.loaded {
                ProgressView()
            }
        }
        .navigationTitle("Downloads")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Sort by", selection: $sort) {
                        ForEach(DownloadsModel.Sort.allCases) { Text($0.title).tag($0) }
                    }
                    NavigationLink {
                        DownloadSettingsView()
                    } label: {
                        Label("Download settings", systemImage: "gearshape")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("Download options")
            }
        }
        .confirmationDialog(
            "Delete all downloads of \(deleting?.title ?? "")?",
            isPresented: Binding(get: { deleting != nil }, set: {
                if !$0 {
                    deleting = nil
                }
            }),
            titleVisibility: .visible
        ) {
            Button("Delete \(deleting.map { formattedSize($0.size) } ?? "")", role: .destructive) {
                if let deleting {
                    withAnimation { model.delete(deleting, app: app) }
                }
            }
        }
        .confirmationDialog(
            "Delete all downloads of \(deletingNovel?.novel.title ?? "")?",
            isPresented: Binding(get: { deletingNovel != nil }, set: {
                if !$0 {
                    deletingNovel = nil
                }
            }),
            titleVisibility: .visible
        ) {
            Button("Delete \(deletingNovel?.chapters.count ?? 0) chapters", role: .destructive) {
                if let deletingNovel {
                    Task { await model.deleteDownloads(of: deletingNovel, app: app) }
                }
            }
        }
        .refreshable {
            await model.load(app: app)
            await model.loadNovels(app: app)
        }
        .task {
            await model.load(app: app)
            await model.loadNovels(app: app)
        }
        // A finished download lands on disk; read the folders again.
        .onChange(of: app.downloads.downloaded) { Task { await model.load(app: app) } }
    }
}

/// Totals over everything downloaded.
private struct DownloadsSummary: View {
    let series: Int
    let chapters: Int
    let size: Int64

    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // Stacked at accessibility text sizes, where three columns would clip.
        AdaptiveStack(horizontalAlignment: .center, spacing: dynamicTypeSize.isAccessibilitySize ? 10 : 0) {
            column("\(series)", "Series", count: series)
            if !dynamicTypeSize.isAccessibilitySize {
                Divider().frame(height: 34)
            }
            column("\(chapters)", "Chapters", count: chapters)
            if !dynamicTypeSize.isAccessibilitySize {
                Divider().frame(height: 34)
            }
            column(formattedSize(size), "Storage")
        }
        .themedCard(padding: 14)
    }

    private func column(_ value: String, _ title: String, count: Int = 0) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.title3.weight(.bold).monospacedDigit())
                .foregroundStyle(palette.readableAccent(on: palette.background))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .numericTransition(count)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// The active queue: progress per chapter, cancel by swipe, retry failures, clear all.
private struct DownloadQueueSection: View {
    let queue: [DownloadManager.Item]

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette

    var body: some View {
        Section {
            ForEach(queue) { item in
                HStack(spacing: 12) {
                    CoverImage(
                        url: item.manga.coverURL,
                        referer: app.referer(sourceID: item.manga.source),
                        cornerRadius: 5
                    )
                    .frame(width: 36)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.manga.displayTitle).font(.subheadline.weight(.semibold)).adaptiveLineLimit(1)
                        Text(item.chapter.name).font(.caption).foregroundStyle(.secondary).adaptiveLineLimit(1)
                        state(item)
                    }
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .combine)
                .accessibilityAction(named: "Cancel download") { app.downloads.cancel(item) }
                .swipeActions {
                    Button("Cancel", systemImage: "xmark", role: .destructive) { app.downloads.cancel(item) }
                }
            }
        } header: {
            HStack {
                Text("Queue")
                Spacer()
                Button("Cancel all", role: .destructive) { app.downloads.clearQueue() }
                    .font(.footnote)
                    .textCase(nil)
            }
        }
        .themedRows()
    }

    @ViewBuilder
    private func state(_ item: DownloadManager.Item) -> some View {
        switch item.state {
        case .queued:
            Text("Waiting").font(.caption2).foregroundStyle(.tertiary)
        case let .downloading(done, total):
            HStack(spacing: 8) {
                ProgressView(value: Double(done), total: Double(max(total, 1))).tint(palette.primary)
                Text("\(done)/\(total)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    .accessibilityLabel("\(done) of \(total) pages")
            }
        case let .failed(message):
            HStack {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(2)
                Spacer()
                Button("Retry") {
                    app.downloads.cancel(item)
                    app.downloads.enqueue([item.chapter], manga: item.manga, app: app)
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderless)
            }
        }
    }
}

/// A downloaded manga: cover, title, source, chapter count and size.
struct DownloadedMangaRow: View {
    let item: DownloadedManga

    @Environment(AppModel.self) private var app

    var body: some View {
        HStack(spacing: 12) {
            CoverImage(
                url: item.manga?.coverURL,
                referer: item.manga.flatMap { app.referer(sourceID: $0.source) },
                cornerRadius: 6
            )
            .frame(width: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.manga?.displayTitle ?? item.title).font(.subheadline.weight(.semibold)).adaptiveLineLimit(2)
                Text(item.sourceName ?? item.sourceFolder).font(.caption).foregroundStyle(.secondary)
                    .adaptiveLineLimit(1)
                let chapters = "\(item.chapters.count) chapter\(item.chapters.count == 1 ? "" : "s")"
                Text("\(chapters) · \(formattedSize(item.size))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
