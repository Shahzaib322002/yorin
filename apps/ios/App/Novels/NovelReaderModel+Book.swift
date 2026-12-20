import Foundation
import MangaData
import NovelCore
import UIKit

// swiftlint:disable cyclomatic_complexity function_body_length
/// The reading experience on top of the chapter flow (docs/NOVELS_PLAN.md, "Design pass: title page and reader"):
/// annotations, the whole-book scrubber, contents, search in the book and the end of the book.
extension NovelReaderModel {
    var isBook: Bool {
        book != nil
    }

    /// What the reader decides `dropCap`, `align` and `smartQuotes` `auto` by: `book` for EPUBs, `web` otherwise.
    var kind: String {
        isBook ? "book" : "web"
    }

    var wordsPerMinute: Double {
        NovelPace.wordsPerMinute
    }

    // MARK: Loading

    func loadBookData() async {
        guard let app else { return }
        extras.annotations = await (try? app.database.novelAnnotations(novelID: novelID)) ?? []
        sendAnnotations()
        if let novel, let book, app.novels.isFileBook(novel) {
            extras.words = NovelBookWords.known(novelID: novelID)
            extras.words = await NovelBookWords.load(novelID: novelID, book: book, chapters: chapters)
        }
    }

    /// The card the reader draws at the end of a chapter in scroll mode: "Next: 6. Low Tide", with its minutes.
    func nextCard() -> Any {
        guard let next = nextChapter else { return NSNull() }
        var card: [String: Any] = ["title": next.name]
        if let minutes = NovelContents.minutes(
            words: next.id.flatMap { extras.words[$0] } ?? 0,
            wordsPerMinute: wordsPerMinute
        ) {
            card["detail"] = NovelContents.minutesLabel(minutes)
        }
        return card
    }

    /// Words per chapter in reading order for the reader's book page numbers; `estimated` when any is a guess.
    func chapterWordsPayload() -> (words: [Int], estimated: Bool) {
        let known = extras.words.values.filter { $0 > 0 }
        let average = known.isEmpty ? NovelPace.wordsPerChapter(novelID: novelID)
            : known.reduce(0, +) / known.count
        var estimated = !isBook
        let list = chapters.map { chapter -> Int in
            if let id = chapter.id, let count = extras.words[id], count > 0 {
                return count
            }
            estimated = true
            return average
        }
        return (list, estimated)
    }

    func openedChapter() {
        guard let pendingSearch = pending.search else {
            if extras.searchOpen || extras.searchBarVisible, NovelBookSearch.isValid(extras.query) {
                bridge.send(["type": "search", "query": extras.query.trimmingCharacters(in: .whitespaces)])
            }
            return
        }
        pending.search = nil
        extras.targetOrdinal = pendingSearch.ordinal
        bridge.send(["type": "search", "query": pendingSearch.query])
    }

    // MARK: Scrubber

    /// Chapters laid end to end by their words, for a book; nil for a web novel (its scrubber is the chapter).
    var segments: [NovelScrub.Segment]? {
        guard isBook, !continuousActive, extras.words.count >= chapters.count, chapters.count > 1 else { return nil }
        let list = chapters.compactMap { chapter in chapter.id.map { NovelScrub.Chapter(id: $0, name: chapter.name) } }
        let average = max(1, extras.words.values.reduce(0, +) / max(1, extras.words.count))
        return NovelScrub.segments(list, weight: { self.extras.words[$0] }, fallback: average)
    }

    /// The scrubber's value: the whole book for a book, the chapter otherwise.
    var scrubValue: Double {
        guard let segments, let id = chapter?.id else { return progression }
        return NovelScrub.toBook(segments, id: id, inChapter: progression)
    }

    func scrubLabel(_ value: Double) -> String {
        let percent = "\(Int((value * 100).rounded())) %"
        guard let segments, let at = NovelScrub.fromBook(segments, value) else { return "\(percent) of this chapter" }
        return "\(at.segment.name) \u{B7} \(percent)"
    }

    func scrub(to value: Double) {
        guard let segments, let at = NovelScrub.fromBook(segments, value) else {
            seek(to: value)
            return
        }
        if at.segment.id == chapter?.id {
            seek(to: at.inChapter)
        } else if let target = chapters.firstIndex(where: { $0.id == at.segment.id }) {
            open(index: target, progression: at.inChapter)
        }
    }

    /// Tick positions between chapters on the whole-book scrubber.
    var scrubTicks: [Double] {
        segments.map { NovelScrub.ticks($0) } ?? []
    }

    /// "Chapter 1: Dusk · 31% · 1 min left in chapter" under the scrubber.
    var positionLine: String {
        var parts: [String] = []
        if let page = extras.bookPage {
            parts.append("p. \(page)")
        }
        if let chapter {
            parts.append(chapter.name)
        }
        parts.append(statusLine)
        return parts.joined(separator: " \u{B7} ")
    }

    // MARK: Contents

    /// A book's table of contents as a tree, with the read states as they are now.
    var contentsTree: [NovelContents.Node] {
        guard let book else { return [] }
        let refs = chapters.compactMap { chapter -> NovelContents.ChapterRef? in
            chapter.id.map {
                NovelContents.ChapterRef(
                    id: $0,
                    url: chapter.url,
                    read: chapter.read,
                    progress: chapter.progress,
                    number: Int(chapter.number),
                    words: extras.words[$0] ?? 0
                )
            }
        }
        return NovelContents.build(toc: book.toc, chapters: refs)
    }

    func openChapter(id: Int64, locator: [String: Any]? = nil) {
        guard let target = chapters.firstIndex(where: { $0.id == id }) else { return }
        extras.sheet = nil
        if target == index {
            if let locator {
                bridge.send(["type": "goto", "locator": locator])
            } else {
                bridge.send(["type": "goto", "progression": 0.0])
            }
        } else {
            open(index: target, locator: locator, progression: locator == nil ? 0 : nil)
        }
    }

    // MARK: Annotations

    private func locatorObject(_ json: String) -> [String: Any]? {
        json.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    private func locatorJSON(_ object: [String: Any]) -> String? {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]))
            .flatMap { String(data: $0, encoding: .utf8) }
    }

    func chapterAnnotations(of chapter: NovelChapterRecord?) -> [NovelAnnotationRecord] {
        guard let chapter else { return [] }
        return extras.annotations.filter { $0.chapterURL == chapter.url }
    }

    func sendAnnotations() {
        guard ready, let chapter else { return }
        let items = chapterAnnotations(of: chapter).compactMap { record -> [String: Any]? in
            guard let id = record.id, let locator = locatorObject(record.locator) else { return nil }
            return [
                "id": id,
                "kind": record.kind == .bookmark ? "bookmark" : "highlight",
                "locator": locator,
                "color": record.color,
                "text": record.text,
                "note": record.note,
            ]
        }
        bridge.send(["type": "annotations", "items": items])
    }

    private func refreshAnnotations() async {
        guard let app else { return }
        extras.annotations = await (try? app.database.novelAnnotations(novelID: novelID)) ?? extras.annotations
        sendAnnotations()
    }

    func annotate(_ message: [String: Any]) {
        guard let app, let chapter else { return }
        let database = app.database
        Task { [weak self] in
            guard let self else { return }
            switch message["action"] as? String {
            case "add":
                guard let object = message["locator"] as? [String: Any], let json = locatorJSON(object) else { return }
                let record = NovelAnnotationRecord(
                    novelID: novelID,
                    chapterURL: chapter.url,
                    locator: json,
                    kind: .highlight,
                    color: (message["color"] as? NSNumber)?.intValue ?? 0,
                    text: message["text"] as? String ?? "",
                    note: message["note"] as? String ?? ""
                )
                try? await database.saveNovelAnnotation(record)
            case "update":
                guard let id = (message["id"] as? NSNumber)?.int64Value,
                      var record = extras.annotations.first(where: { $0.id == id }) else { return }
                if let color = (message["color"] as? NSNumber)?.intValue {
                    record.color = color
                }
                if let note = message["note"] as? String {
                    record.note = note
                }
                try? await database.saveNovelAnnotation(record)
            case "remove":
                if let id = (message["id"] as? NSNumber)?.int64Value {
                    try? await database.deleteNovelAnnotation(id: id)
                }
            default:
                return
            }
            await refreshAnnotations()
        }
    }

    func bookmark(_ message: [String: Any]) {
        guard let app, let chapter else { return }
        let database = app.database
        Task { [weak self] in
            guard let self else { return }
            switch message["action"] as? String {
            case "add":
                guard let object = message["locator"] as? [String: Any], let json = locatorJSON(object) else { return }
                let record = NovelAnnotationRecord(
                    novelID: novelID,
                    chapterURL: chapter.url,
                    locator: json,
                    kind: .bookmark,
                    text: message["text"] as? String ?? ""
                )
                try? await database.saveNovelAnnotation(record)
                showToast("Bookmark added")
            case "remove":
                if let id = (message["id"] as? NSNumber)?.int64Value {
                    try? await database.deleteNovelAnnotation(id: id)
                }
            default:
                return
            }
            await refreshAnnotations()
        }
    }

    func toggleBookmark() {
        bridge.send(["type": "toggleBookmark"])
        chromeTick += 1
    }

    func delete(_ annotation: NovelAnnotationRecord) {
        guard let app, let id = annotation.id else { return }
        let database = app.database
        Task { [weak self] in
            try? await database.deleteNovelAnnotation(id: id)
            await self?.refreshAnnotations()
        }
    }

    /// Opens a bookmark or highlight where it was made.
    func open(_ annotation: NovelAnnotationRecord) {
        guard let target = chapters.first(where: { $0.url == annotation.chapterURL })?.id else { return }
        openChapter(id: target, locator: locatorObject(annotation.locator))
    }

    func chapterName(forURL url: String) -> String {
        chapters.first { $0.url == url }?.name ?? ""
    }

    func readAloudHere(_ message: [String: Any]) {
        guard let id = (message["id"] as? NSNumber)?.intValue else { return }
        extras.speakFrom = id
        if speaker.active {
            speaker.stop()
        }
        autoRunning = false
        speaker.begin()
        requestSentences(attempt: 0)
        keepAwakeChanged()
        sendSettings()
    }

    func showToast(_ text: String) {
        extras.toast = text
        extras.toastTask?.cancel()
        extras.toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            self?.extras.toast = nil
        }
    }

    // MARK: Search in the book

    /// "Searching every chapter" or "Searching the 12 downloaded chapters and the open one".
    var searchScope: String {
        if isBook {
            return "Searching every chapter of \(novel?.title ?? "the book")."
        }
        let count = chapters.filter(\.downloaded).count
        return "Searching the \(count) downloaded \(count == 1 ? "chapter" : "chapters") and the open one. "
            + "Download more to search them too."
    }

    func searchChanged() {
        extras.searchTask?.cancel()
        extras.results = []
        extras.searchFailed = 0
        let query = extras.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard NovelBookSearch.isValid(query) else {
            extras.searching = false
            extras.matchCount = 0
            extras.matchAt = -1
            bridge.send(["type": "search", "query": ""])
            return
        }
        bridge.send(["type": "search", "query": query])
        let scope = chapters.filter { isBook || $0.downloaded || $0.id == chapter?.id }
        extras.searching = true
        extras.searchDone = 0
        extras.searchTotal = scope.count
        let book = book
        let novelID = novelID
        let openID = chapter?.id
        let openHTML = content?.html
        extras.searchTask = Task { [weak self] in
            for item in scope {
                if Task.isCancelled {
                    return
                }
                let name = item.name
                let url = item.url
                let id = item.id
                let html: String? = await Task.detached(priority: .userInitiated) {
                    if id == openID, let openHTML {
                        return openHTML
                    }
                    if let book {
                        return book.resource(at: url).flatMap { String(data: $0, encoding: .utf8) }
                    }
                    guard let id else { return nil }
                    return (try? Data(contentsOf: NovelFiles.downloadFile(novelID: novelID, chapterID: id)))
                        .flatMap { String(data: $0, encoding: .utf8) }
                }.value
                if Task.isCancelled {
                    return
                }
                guard let self else { return }
                if let html, let id {
                    let found = await Task.detached(priority: .userInitiated) {
                        NovelBookSearch.hits(inHTML: html, query: query)
                    }.value
                    if !found.hits.isEmpty {
                        extras.results.append(.init(chapterID: id, name: name, hits: found.hits))
                    }
                } else {
                    extras.searchFailed += 1
                }
                extras.searchDone += 1
            }
            self?.extras.searching = false
        }
    }

    func closeSearch() {
        extras.searchTask?.cancel()
        extras.searching = false
        extras.searchOpen = false
        extras.searchBarVisible = false
        extras.query = ""
        extras.results = []
        extras.matchCount = 0
        extras.matchAt = -1
        extras.targetOrdinal = nil
        bridge.send(["type": "search", "query": ""])
    }

    /// Opens a result: marks the matches in this chapter and steps to the one that was picked.
    func pick(_ hit: NovelBookSearch.Hit, in chapterID: Int64) {
        let query = extras.query.trimmingCharacters(in: .whitespacesAndNewlines)
        extras.searchOpen = false
        extras.searchBarVisible = true
        if chapterID == chapter?.id {
            extras.targetOrdinal = hit.ordinal
            bridge.send(["type": "search", "query": query])
        } else if let target = chapters.firstIndex(where: { $0.id == chapterID }) {
            pending.search = (query, hit.ordinal)
            open(index: target, progression: 0)
        }
    }

    func searchResult(_ message: [String: Any]) {
        let count = (message["count"] as? NSNumber)?.intValue ?? 0
        let current = (message["current"] as? NSNumber)?.intValue ?? -1
        extras.matchCount = count
        extras.matchAt = current
        guard let target = extras.targetOrdinal else { return }
        if count == 0 || current == target || target >= count {
            extras.targetOrdinal = nil
        } else {
            bridge.send(["type": "searchStep", "dir": target > current ? 1 : -1])
        }
    }

    /// The next or previous match: in this chapter, then in the next chapter that has one.
    func stepSearch(_ direction: Int) {
        let here = chapter?.id
        let edge = direction > 0 ? extras.matchAt >= extras.matchCount - 1 : extras.matchAt <= 0
        if extras.matchCount > 0, !edge {
            bridge.send(["type": "searchStep", "dir": direction])
            return
        }
        let others = extras.results.filter { $0.chapterID != here }
        guard !others.isEmpty else {
            if extras.matchCount > 0 {
                bridge.send(["type": "searchStep", "dir": direction])
            }
            return
        }
        let order: (Int64) -> Int = { id in self.chapters.firstIndex { $0.id == id } ?? 0 }
        let at = here.map(order) ?? 0
        let ahead = direction > 0
            ? others.first { order($0.chapterID) > at }
            : others.last { order($0.chapterID) < at }
        let target = ahead ?? (direction > 0 ? others.first : others.last)
        guard let target, let hit = direction > 0 ? target.hits.first : target.hits.last else { return }
        pick(hit, in: target.chapterID)
    }

    // MARK: End of the book

    func reachedEnd() {
        if isBook {
            finishedBook = true
        }
        chromeVisible = true
        extras.bookmarked = false
        // Auto-scroll stops at the end of the book.
        stopAuto()
    }

    func markBookFinished() {
        guard let app else { return }
        let ids = chapters.compactMap(\.id)
        let database = app.database
        let novelID = novelID
        let numbers = chapters.map(\.number)
        Task { [weak self] in
            try? await database.setNovelChaptersRead(chapterIDs: ids, true)
            await app.novelTracking.chaptersRead(novelID: novelID, numbers: numbers)
            guard let self else { return }
            chapters = await (try? database.novelChapters(novelID: novelID)) ?? chapters
            showToast("Marked as finished")
        }
    }

    func readAgain() {
        finishedBook = false
        open(index: 0, progression: 0)
    }
}

// swiftlint:enable cyclomatic_complexity function_body_length
