import Foundation
import MangaCore
import MangaData
import Observation

/// The manga title page's state: the stored title and chapters (followed live), refreshed from the source when the
/// title is new or has no chapters, the library toggle, and read marks.
@MainActor
@Observable
final class TVMangaTitleModel {
    let mangaID: Int64
    private(set) var manga: MangaRecord?
    /// Chapters newest first (source order), the hidden scanlators' left out.
    private(set) var chapters: [ChapterRecord] = []
    private(set) var phase = TVLoad<Void>.loading
    private(set) var refreshing = false
    var notice: String?
    @ObservationIgnored private var observation: Task<Void, Never>?
    @ObservationIgnored private var started = false

    init(mangaID: Int64) {
        self.mangaID = mangaID
    }

    deinit {
        observation?.cancel()
    }

    var inLibrary: Bool {
        manga?.favorite ?? false
    }

    /// The chapter Read and Continue open: the oldest unread one.
    var resume: ChapterRecord? {
        TVMangaResume.next(chapters)
    }

    var hasStarted: Bool {
        TVMangaResume.hasStarted(chapters)
    }

    var readCount: Int {
        chapters.count { $0.read }
    }

    func load(app: TVModel) async {
        guard !started else { return }
        started = true
        manga = try? await app.database.manga(id: mangaID)
        guard manga != nil else {
            phase = .failed("This title is no longer in your library.")
            return
        }
        await app.manga.start()
        observe(app: app)
        let stored = await (try? app.database.chapters(mangaID: mangaID)) ?? []
        if manga?.initialized != true || stored.isEmpty {
            await refresh(app: app)
        } else {
            phase = .ready(())
        }
    }

    private func observe(app: TVModel) {
        let stream = app.database.observeChapters(mangaID: mangaID)
        observation = Task { [weak self] in
            do {
                for try await list in stream {
                    guard let self else { return }
                    let record = try? await app.database.manga(id: mangaID)
                    manga = record ?? manga
                    chapters = ScanlatorFilter.visible(list, manga: manga)
                }
            } catch {
                self?.notice = error.localizedDescription
            }
        }
    }

    /// Details and chapters from the source, as the iOS series page's refresh.
    func refresh(app: TVModel) async {
        guard let record = manga else { return }
        guard let source = app.manga.source(id: record.source) else {
            phase = chapters
                .isEmpty ? .failed("The source for this title is not installed on this Apple TV.") : .ready(())
            return
        }
        refreshing = true
        defer { refreshing = false }
        do {
            let update = try await source.mangaUpdate(
                record.sManga,
                chapters: chapters.map(\.sChapter),
                fetchDetails: true,
                fetchChapters: true
            )
            if let updated = try await app.database.updateDetails(mangaID: mangaID, from: update.manga) {
                manga = updated
            }
            if !update.chapters.isEmpty, let current = manga {
                try await app.database.syncChapters(update.chapters, manga: current)
            }
            phase = .ready(())
        } catch {
            phase = chapters.isEmpty ? .failed(TVPlayerModel.text(error)) : .ready(())
            if !chapters.isEmpty {
                notice = "Couldn't refresh: \(TVPlayerModel.text(error))"
            }
        }
    }

    func toggleLibrary(app: TVModel) async {
        guard let record = manga, let id = record.id else { return }
        try? await app.database.setFavorite(mangaID: id, !record.favorite)
        manga = try? await app.database.manga(id: id)
        await app.refreshCounts()
    }

    func setRead(_ chapter: ChapterRecord, _ read: Bool, app: TVModel) async {
        guard let id = chapter.id else { return }
        try? await app.database.setRead(chapterIDs: [id], read, finishedAt: read ? .now : nil)
    }

    /// Marks this chapter and every older one read (a chapter list's "read up to here").
    func markReadUpTo(_ chapter: ChapterRecord, app: TVModel) async {
        let older = chapters.filter { $0.sourceOrder >= chapter.sourceOrder && !$0.read }
        try? await app.database.setRead(chapterIDs: older.compactMap(\.id), true, finishedAt: .now)
    }
}
