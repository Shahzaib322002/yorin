import Foundation
import MangaData
import NovelCore
import SwiftUI

/// How the page moves: one page at a time, a scroll within the chapter, or an endless scroll that runs on into the next
/// chapters (the quick settings' "Mode").
enum NovelReadingMode: String, CaseIterable, Identifiable {
    case paged, scroll, continuous

    var id: String {
        rawValue
    }

    var title: LocalizedStringResource {
        switch self {
        case .paged: "Paged"
        case .scroll: "Scroll"
        case .continuous: "Continuous"
        }
    }

    var systemImage: String {
        switch self {
        case .paged: "book"
        case .scroll: "rectangle.portrait.arrowtriangle.2.outward"
        case .continuous: "square.stack"
        }
    }

    var explanation: LocalizedStringResource {
        switch self {
        case .paged: "One page at a time. Tap the sides or swipe to turn."
        case .scroll: "The chapter scrolls. At its end, the next one opens."
        case .continuous: "Chapters follow each other as you scroll, like the manga long strip."
        }
    }
}

/// Continuous scroll, the reading mode and auto-scroll, on top of the chapter flow.
extension NovelReaderModel {
    /// The mode is the saved scroll/paged setting plus this device's continuous choice.
    var readingMode: NovelReadingMode {
        get {
            if settings.mode == "paged" {
                return .paged
            }
            return continuousOn ? .continuous : .scroll
        }
        set {
            let wasContinuous = continuousActive
            continuousOn = newValue == .continuous
            UserDefaults.standard.set(continuousOn, forKey: Self.continuousKey)
            settings.mode = newValue == .paged ? "paged" : "scroll"
            if newValue == .paged {
                autoRunning = false
            }
            // Appended chapters come or go with the mode: the open chapter starts over at the same place.
            if wasContinuous != continuousActive, chapter != nil, ready, !loading {
                open(index: index, progression: progression)
            }
        }
    }

    /// Continuous scroll is on for what is open.
    var continuousActive: Bool {
        continuousOn && settings.mode == "scroll"
    }

    /// Auto-scroll has a meaning in the scroll modes only.
    var autoScrollAvailable: Bool {
        settings.mode == "scroll"
    }

    // MARK: Appending

    /// Keeps the next chapter on the page below the last one, one ahead of the reading line.
    func appendNextIfNeeded() {
        let ids = chapters.compactMap(\.id)
        guard continuousActive, ready, !loading, !appending, appendFailure == nil, let app, let novel,
              let next = NovelContinuous.nextToAppend(chapterIDs: ids, loaded: loadedIDs),
              let item = chapters.first(where: { $0.id == ids[next] }) else { return }
        appending = true
        appendTask?.cancel()
        appendTask = Task { [weak self] in
            do {
                let loaded = try await NovelContentLoader(hub: app.novels).load(novel: novel, chapter: item)
                guard !Task.isCancelled, let self else { return }
                appended(item, loaded)
            } catch {
                guard !Task.isCancelled, let self else { return }
                appending = false
                appendFailure = NovelFailure(error, site: site)
            }
        }
    }

    private func appended(_ item: NovelChapterRecord, _ loaded: NovelChapterContent) {
        appending = false
        let ids = chapters.compactMap(\.id)
        guard continuousActive, let id = item.id,
              NovelContinuous.nextToAppend(chapterIDs: ids, loaded: loadedIDs).map({ ids[$0] }) == id else { return }
        bridge.send(appendMessage(item, loaded, before: false))
        loadedIDs.append(id)
        loadedWords[id] = loaded.words
        // The previous chapter goes in once the one below it is in (the page settles first).
        prependPreviousIfNeeded()
    }

    /// The `append` message for a chapter: its opening (kicker, title) and a line with its reading time.
    private func appendMessage(
        _ item: NovelChapterRecord,
        _ loaded: NovelChapterContent,
        before: Bool
    ) -> [String: Any] {
        let opening = NovelChapterOpening.of(
            name: item.name,
            number: item.number >= 0 ? item.number : nil,
            isBook: isBook
        )
        var message: [String: Any] = [
            "type": "append",
            "html": loaded.html,
            "chapter": item.id ?? 0,
            "baseUrl": loaded.baseURL.absoluteString,
            "title": opening.title,
            "chapterIndex": chapters.firstIndex { $0.id == item.id } ?? 0,
        ]
        if !opening.kicker.isEmpty {
            message["kicker"] = opening.kicker
        }
        let detail = NovelContinuous.dividerDetail(words: loaded.words, wordsPerMinute: wordsPerMinute)
        if !detail.isEmpty {
            message["detail"] = detail
        }
        if before {
            message["before"] = true
        }
        return message
    }

    /// Keeps the previous chapter above the first one on the page, so the scroll can go back up into it.
    func prependPreviousIfNeeded() {
        let ids = chapters.compactMap(\.id)
        guard continuousActive, ready, !loading, !prepending, let app, let novel,
              let previous = NovelContinuous.previousToPrepend(chapterIDs: ids, loaded: loadedIDs),
              let item = chapters.first(where: { $0.id == ids[previous] }) else { return }
        prepending = true
        Task { [weak self] in
            let loaded = try? await NovelContentLoader(hub: app.novels).load(novel: novel, chapter: item)
            guard let self else { return }
            // The reader restores the saved place a moment after it opens; a chapter put above before that would
            // move the page out from under it.
            try? await Task.sleep(for: .seconds(1.5))
            prepending = false
            guard let loaded, continuousActive, let id = item.id,
                  NovelContinuous.previousToPrepend(chapterIDs: ids, loaded: loadedIDs).map({ ids[$0] }) == id
            else { return }
            let atStart = progression < 0.02
            bridge.send(appendMessage(item, loaded, before: true))
            loadedIDs.insert(id, at: 0)
            loadedWords[id] = loaded.words
            // Still at the top of the chapter that was opened: keep its heading in view (a saved place further in
            // stays where it is: the reader holds what is on screen in place).
            // The reader re-lays the page out a moment after the insert and drops back to the first line; the heading
            // is put back after that.
            if atStart, let current = chapter?.id {
                try? await Task.sleep(for: .milliseconds(800))
                if progression < 0.05, chapter?.id == current {
                    bridge.send(["type": "activateChapter", "chapter": current])
                }
            }
        }
    }

    /// The reader has no way to say "load again": Retry asks for the same chapter once more.
    func retryAppend() {
        appendFailure = nil
        appendNextIfNeeded()
    }

    /// The reading line moved into another chapter of the scroll: it becomes the open one. A chapter passed on the way
    /// down is read; one the line went back up from is not touched.
    func activeChapterChanged(_ id: Int64) {
        guard let newIndex = chapters.firstIndex(where: { $0.id == id }), newIndex != index,
              let from = chapter?.id,
              let crossing = NovelContinuous.crossing(from: from, to: id, order: chapters.compactMap(\.id))
        else { return }
        for finished in crossing.finished {
            finish(chapterID: finished)
        }
        index = newIndex
        resetPlace(for: chapters[newIndex])
        chapterWords = loadedWords[id] ?? chapterWords
        extras.bookmarked = false
        sendAnnotations()
        // Keep one chapter ahead of the reading line, and one behind it.
        appendNextIfNeeded()
        prependPreviousIfNeeded()
    }

    // MARK: Auto-scroll

    /// A new speed while it runs, or the saved one for the next start.
    func setAutoSpeed(_ step: Int) {
        settings.autoScroll = NovelAutoScroll.clamped(step)
    }

    func stopAuto() {
        guard autoRunning else { return }
        autoRunning = false
        sendSettings()
    }

    // MARK: Selection

    /// "Highlight" in the system text menu: the reader highlights the selection and sends it back as an annotation.
    func highlightSelection() {
        bridge.send(["type": "highlightSelection", "color": 0])
    }
}

/// The words on the reader's chrome.
extension NovelReaderModel {
    /// "Ch. 13 · Rain on the Pass", or just the chapter's name when it has no number.
    var chapterLine: String {
        guard let chapter else { return "" }
        let label = label(chapter)
        return label == chapter.name || label.isEmpty ? chapter.name : "\(label) \u{B7} \(chapter.name)"
    }

    /// "Page 7 of 21": the screens of the open chapter.
    var pageLine: String {
        pages > 0 ? String(localized: "Page \(page + 1) of \(pages)") : ""
    }

    /// "34% · 6 min left".
    var progressLine: String {
        let percent = "\(Int((progression * 100).rounded()))%"
        guard let minutesLeft else { return percent }
        let left = NovelReadingMath.timeLeftLabel(minutes: Double(minutesLeft))
        return left.isEmpty ? percent : "\(percent) \u{B7} \(left)"
    }
}
