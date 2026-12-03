import MangaData
import SwiftUI

/// A series personal data names, found in the database: library series with their counts,
/// others (queued or listed from a source) with the stored manga only.
struct ResolvedSeries: Identifiable, Equatable {
    let key: SeriesKey
    let manga: MangaRecord
    /// Unread chapters, when the series is in the library.
    var unread: Int?

    var id: SeriesKey {
        key
    }

    /// Looks up `keys` in the library, then the database; unknown ones are left out.
    static func load(_ keys: [SeriesKey], app: AppModel) async -> [SeriesKey: ResolvedSeries] {
        guard !keys.isEmpty else { return [:] }
        let library = await (try? app.database.library()) ?? []
        var found: [SeriesKey: ResolvedSeries] = [:]
        for item in library {
            let key = SeriesKey(item.manga)
            found[key] = ResolvedSeries(key: key, manga: item.manga, unread: item.unread)
        }
        for key in Set(keys) where found[key] == nil {
            guard let source = key.source, let url = key.url,
                  let manga = try? await app.database.manga(url: url, source: source) else { continue }
            found[key] = ResolvedSeries(key: key, manga: manga)
        }
        return found
    }

    var subtitle: String? {
        unread.map { $0 == 0 ? "All caught up" : $0 == 1 ? "1 unread" : "\($0) unread" }
    }
}

/// The binge queue: series lined up to read next, in the reader's order. Drag to reorder,
/// swipe to take one out. Finishing a series offers the next one here.
struct BingeQueueView: View {
    @Environment(AppModel.self) private var app
    @State private var resolved: [SeriesKey: ResolvedSeries] = [:]

    private var store: PersonalStore {
        .shared
    }

    /// The queued library series, in queue order.
    static func queued(_ queue: [SeriesKey], items: [LibraryManga]) -> [LibraryManga] {
        let byKey = Dictionary(items.map { (SeriesKey($0.manga), $0) }) { first, _ in first }
        return queue.compactMap { byKey[$0] }
    }

    var body: some View {
        List {
            Section {
                ForEach(store.queue, id: \.self) { key in
                    if let series = resolved[key] {
                        NavigationLink(value: Route.manga(id: series.manga.id ?? 0)) {
                            MangaListRow(
                                title: series.manga.displayTitle,
                                coverURL: series.manga.coverURL,
                                referer: app.referer(sourceID: series.manga.source),
                                subtitle: series.subtitle
                            )
                        }
                    } else {
                        Text("Series not found").foregroundStyle(.secondary)
                    }
                }
                .onMove { store.moveQueue(from: $0, to: $1) }
                .onDelete { offsets in
                    for key in offsets.map({ store.queue[$0] }) {
                        store.removeFromQueue(key)
                    }
                }
            } footer: {
                Text("Add series from their page or by holding a cover in the library. When you finish a "
                    + "series, the reader offers the next one with chapters left.")
            }
            .themedRows()
        }
        .overlay {
            if store.queue.isEmpty {
                ContentUnavailableView(
                    "Nothing queued",
                    systemImage: "text.line.first.and.arrowtriangle.forward",
                    description: Text("Line up series to binge, one after another.")
                )
            }
        }
        .navigationTitle("Binge queue")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
        .toolbar {
            if !store.queue.isEmpty {
                EditButton()
            }
        }
        .task(id: store.queue) { resolved = await ResolvedSeries.load(store.queue, app: app) }
    }
}

/// At the end of a series' last chapter: the next queued series with chapters left, opened at
/// its next chapter.
struct QueueNextOffer: View {
    let manga: MangaRecord?

    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @State private var next: (manga: MangaRecord, chapter: ChapterRecord)?

    var body: some View {
        Group {
            if let next, let mangaID = next.manga.id, let chapterID = next.chapter.id {
                Button {
                    Haptics.play(.press)
                    navigate(.reader(mangaID: mangaID, chapterID: chapterID))
                } label: {
                    Label("Next in queue: \(next.manga.displayTitle)", systemImage: "play.fill")
                        .lineLimit(1)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityIdentifier("queue-next")
            }
        }
        .task(id: manga?.id) { await load() }
    }

    private func load() async {
        guard let manga else { return }
        let queue = PersonalStore.shared.queue
        let current = SeriesKey(manga)
        guard queue.contains(where: { $0 != current }) else { return }
        // Each queued series' next chapter, worked out before choosing.
        var chapters: [SeriesKey: (MangaRecord, ChapterRecord)] = [:]
        for key in queue where key != current {
            guard let source = key.source, let url = key.url,
                  let found = try? await app.database.manga(url: url, source: source), let id = found.id,
                  let stored = try? await app.database.chapters(mangaID: id),
                  case let list = ScanlatorFilter.visible(stored, manga: found),
                  let chapter = UpNextLogic.nextChapter(in: list) else { continue }
            chapters[key] = (found, chapter)
        }
        if let key = BingeQueueLogic.next(after: current, in: queue, hasChaptersLeft: { chapters[$0] != nil }),
           let found = chapters[key] {
            next = (found.0, found.1)
        }
    }
}
