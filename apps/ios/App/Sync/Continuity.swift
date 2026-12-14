import CoreSpotlight
import Foundation
import MangaCore
import MangaData
import Observation
import os
import SwiftUI

/// Handoff: the details page advertises "viewing manga X" and the reader "reading chapter Y of
/// X at page Z"; the other device (signed by the same Apple ID, so same team) opens the manga or
/// resumes the chapter at that page. Manga are matched by source and URL, so the receiving side
/// finds its own copy, or creates one from the source if it has none.
enum Handoff {
    /// Listed in `NSUserActivityTypes` (Info.plist); both builds use the same types, so
    /// Tachiyomi and Shiori hand off to each other.
    static let mangaType = "app.yorin.reader.manga"
    static let chapterType = "app.yorin.reader.chapter"

    enum Key {
        static let source = "source"
        static let url = "url"
        static let title = "title"
        static let thumbnail = "thumbnail"
        static let chapterURL = "chapterURL"
        static let chapterName = "chapterName"
        static let page = "page"
    }

    static func describe(_ activity: NSUserActivity, manga: MangaRecord, webURL: URL?) {
        activity.title = manga.title
        activity.isEligibleForHandoff = true
        activity.isEligibleForSearch = false
        activity.webpageURL = webURL
        activity.targetContentIdentifier = "\(manga.source)\n\(manga.url)"
        var info: [String: Any] = [
            Key.source: String(manga.source),
            Key.url: manga.url,
            Key.title: manga.title,
        ]
        if let thumbnail = manga.thumbnailURL {
            info[Key.thumbnail] = thumbnail
        }
        activity.userInfo = info
        activity.requiredUserInfoKeys = [Key.source, Key.url]
    }

    static func describe(
        _ activity: NSUserActivity,
        manga: MangaRecord,
        chapter: ChapterRecord,
        page: Int,
        webURL: URL?
    ) {
        describe(activity, manga: manga, webURL: webURL)
        activity.title = "\(manga.title) – \(chapter.name)"
        activity.addUserInfoEntries(from: [
            Key.chapterURL: chapter.url,
            Key.chapterName: chapter.name,
            Key.page: page,
        ])
        activity.requiredUserInfoKeys = [Key.source, Key.url, Key.chapterURL]
    }

    /// What an incoming activity points at.
    struct Target: Equatable, Sendable {
        var source: Int64
        var url: String
        var title: String
        var thumbnail: String?
        var chapterURL: String?
        var page: Int?
    }

    static func target(from userInfo: [AnyHashable: Any]?) -> Target? {
        guard let info = userInfo, let url = info[Key.url] as? String else { return nil }
        let source = (info[Key.source] as? String).flatMap(Int64.init) ?? (info[Key.source] as? NSNumber)?.int64Value
        guard let source else { return nil }
        return Target(
            source: source,
            url: url,
            title: info[Key.title] as? String ?? url,
            thumbnail: info[Key.thumbnail] as? String,
            chapterURL: info[Key.chapterURL] as? String,
            page: (info[Key.page] as? NSNumber)?.intValue ?? info[Key.page] as? Int
        )
    }
}

/// Opens what Handoff and Spotlight ask for: a request the shell turns into navigation, and
/// the page a handed-off chapter should resume at.
@MainActor
@Observable
final class ContinuityCenter {
    struct Request: Equatable {
        let id = UUID()
        let route: Route
    }

    private(set) var request: Request?
    private(set) var message: String?
    @ObservationIgnored private var resumePages: [Int64: Int] = [:]
    private static let logger = Logger(subsystem: "Tachiyomi", category: "continuity")

    func open(_ route: Route) {
        request = Request(route: route)
    }

    func dismissMessage() {
        message = nil
    }

    /// The page a handed-off chapter opens at, once.
    func takeResumePage(chapterID: Int64) -> Int? {
        resumePages.removeValue(forKey: chapterID)
    }

    /// Opens `chapterID` at `page` next time, once (a page bookmark).
    func setResumePage(_ page: Int, chapterID: Int64) {
        resumePages[chapterID] = page
    }

    /// A Spotlight result: `manga/<id>`.
    func continueSpotlight(_ activity: NSUserActivity) {
        guard let identifier = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
              let id = SpotlightIndexer.mangaID(from: identifier) else { return }
        open(.manga(id: id))
    }

    func continueHandoff(_ target: Handoff.Target?, app: AppModel) async {
        guard let target else { return }
        do {
            let found = try await resolve(target, app: app)
            if let chapterID = found.chapterID {
                if let page = target.page {
                    resumePages[chapterID] = page
                }
                open(.reader(mangaID: found.mangaID, chapterID: chapterID))
            } else {
                open(.manga(id: found.mangaID))
            }
        } catch {
            Self.logger.error("Handoff failed: \(error.localizedDescription, privacy: .public)")
            message = "Couldn't open \(target.title): \(error.localizedDescription)"
        }
    }

    /// This device's manga for `target` (made from it when missing) and the target's chapter, fetching the chapter
    /// list from the source when the chapter is not here yet. Handoff and Continue on both open through this.
    func resolve(_ target: Handoff.Target, app: AppModel) async throws -> (mangaID: Int64, chapterID: Int64?) {
        let manga = try await localManga(for: target, app: app)
        guard let mangaID = manga.id else { throw CocoaError(.fileNoSuchFile) }
        guard let chapterURL = target.chapterURL,
              let chapter = try await chapter(chapterURL, of: manga, app: app)
        else { return (mangaID, nil) }
        return (mangaID, chapter.id)
    }

    /// This device's copy, made from what the other device sent if there is none; the details
    /// page fetches the rest from the source.
    private func localManga(for target: Handoff.Target, app: AppModel) async throws -> MangaRecord {
        if let manga = try await app.database.manga(url: target.url, source: target.source) {
            return manga
        }
        return try await app.database.networkToLocalManga(
            SManga(url: target.url, title: target.title, thumbnailURL: target.thumbnail),
            source: target.source
        )
    }

    /// The chapter by URL, fetching the chapter list from the source if it is not here yet.
    private func chapter(_ url: String, of manga: MangaRecord, app: AppModel) async throws -> ChapterRecord? {
        guard let mangaID = manga.id else { return nil }
        if let chapter = try await app.database.chapters(mangaID: mangaID).first(where: { $0.url == url }) {
            return chapter
        }
        guard let source = app.catalog(id: manga.source) else { return nil }
        let chapters = try await source.chapters(manga.sManga)
        guard !chapters.isEmpty else { return nil }
        try await app.database.syncChapters(chapters, manga: manga)
        return try await app.database.chapters(mangaID: mangaID).first { $0.url == url }
    }
}

// MARK: - Views

extension View {
    /// Advertises the manga on the details page for Handoff.
    func mangaHandoff(_ manga: MangaRecord?) -> some View {
        modifier(MangaHandoff(manga: manga))
    }

    /// Advertises the chapter and page being read for Handoff.
    func readerHandoff(manga: MangaRecord?, chapter: ChapterRecord?, page: Int) -> some View {
        modifier(ReaderHandoff(manga: manga, chapter: chapter, page: page))
    }

    /// Opens Handoff and Spotlight requests in the shell: switches to the library tab and
    /// pushes the page on its stack (the tab bar and the iPad sidebar share the stacks).
    func continuityNavigation(
        selection: Binding<RootView.Tab>,
        paths: Binding<[RootView.Tab: NavigationPath]>
    ) -> some View {
        modifier(ContinuityNavigation(selection: selection, paths: paths))
    }
}

private struct MangaHandoff: ViewModifier {
    let manga: MangaRecord?

    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.userActivity(Handoff.mangaType, isActive: manga != nil && app.sync.handoffEnabled) { activity in
            guard let manga else { return }
            Handoff.describe(activity, manga: manga, webURL: webURL(manga.url, source: manga.source))
        }
    }

    private func webURL(_ url: String, source: Int64) -> URL? {
        ReaderModel.webURL(chapterURL: url, baseURL: app.source(id: source)?.baseURL)
    }
}

private struct ReaderHandoff: ViewModifier {
    let manga: MangaRecord?
    let chapter: ChapterRecord?
    let page: Int

    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.userActivity(
            Handoff.chapterType,
            isActive: manga != nil && chapter != nil && app.sync.handoffEnabled
        ) { activity in
            guard let manga, let chapter else { return }
            let webURL = ReaderModel.webURL(chapterURL: chapter.url, baseURL: app.source(id: manga.source)?.baseURL)
            Handoff.describe(activity, manga: manga, chapter: chapter, page: page, webURL: webURL)
        }
    }
}

private struct ContinuityNavigation: ViewModifier {
    @Binding var selection: RootView.Tab
    @Binding var paths: [RootView.Tab: NavigationPath]

    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content
            .onChange(of: app.continuity.request) { _, request in
                guard let request else { return }
                selection = .library
                var path = NavigationPath()
                if case let .reader(mangaID, _) = request.route {
                    // Back from the reader lands on the manga, as when reading from its page.
                    path.append(Route.manga(id: mangaID))
                }
                path.append(request.route)
                paths[.library] = path
            }
            .alert(
                "Couldn't continue",
                isPresented: Binding { app.continuity.message != nil } set: { _ in app.continuity.dismissMessage() }
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(app.continuity.message ?? "")
            }
    }
}
