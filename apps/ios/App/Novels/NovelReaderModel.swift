// swiftlint:disable file_length
import Foundation
import MangaData
import NovelCore
import Observation
import UIKit

/// The reader's state and the bridge protocol (shared/novel-reader/README.md): it opens chapters in the web reader,
/// saves the position, moves between chapters and decides when a chapter counts as read.
@MainActor
@Observable
final class NovelReaderModel { // swiftlint:disable:this type_body_length
    let novelID: Int64
    let bridge = NovelReaderBridge()

    private(set) var novel: NovelRecord?
    var chapters: [NovelChapterRecord] = []
    var index = 0
    private(set) var loading = true
    private(set) var failure: NovelFailure?
    var finishedBook = false
    var chromeVisible = false
    private(set) var progression = 0.0
    private(set) var page = 0
    private(set) var pages = 0
    var chapterWords = NovelReadingMath.fallbackChapterWords
    var settings: NovelReaderSettings
    var perTitle: Bool
    var profiles: [NovelReaderProfile]
    /// Auto-scroll / auto page turn is running (the speed is `settings.autoScroll`).
    var autoRunning = false
    private(set) var minutesLeft: Int?
    let speaker = NovelSpeaker()
    let sleepTimer = NovelSleepTimer()
    /// An outside link waiting for the user's yes.
    var pendingLink: URL?
    private(set) var book: EpubBook?
    /// Annotations, search, the whole-book scrubber and the sheet (`NovelReaderModel+Book.swift`).
    let extras = NovelReaderExtras()
    /// The chrome stays up while the reader interacts with it; each touch restarts the hide timer.
    var chromeTick = 0
    /// Continuous scroll (Reading mode "Continuous"): the next chapters are appended below the open one. This device's
    /// choice, on top of `settings.mode == "scroll"`.
    var continuousOn = UserDefaults.standard.bool(forKey: NovelReaderModel.continuousKey)
    /// The next chapter is being fetched for the scroll, or it could not be (Retry shows).
    var appending = false
    var appendFailure: NovelFailure?
    /// The speed panel of auto-scroll shows.
    var autoSpeedVisible = false

    @ObservationIgnored var app: AppModel?
    @ObservationIgnored var incognito = false
    @ObservationIgnored private var systemDark = false
    @ObservationIgnored var ready = false
    @ObservationIgnored var content: NovelChapterContent?
    @ObservationIgnored var startAtEnd = false
    /// Where the next `open` lands: a saved place, a position in the chapter, or a search match to step to.
    @ObservationIgnored var pending = NovelReaderPending()
    @ObservationIgnored private var lastSave: Date?
    @ObservationIgnored private var lastProgression = 0.0
    @ObservationIgnored private var prefetched: (id: Int64, content: NovelChapterContent)?
    @ObservationIgnored private var prefetching: Int64?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    /// Continuous scroll: the chapters on the page in order, and the words of each, for the divider.
    @ObservationIgnored var loadedIDs: [Int64] = []
    @ObservationIgnored var loadedWords: [Int64: Int] = [:]
    @ObservationIgnored var appendTask: Task<Void, Never>?
    @ObservationIgnored var prepending = false
    static let continuousKey = "novel_reader_continuous"

    init(novelID: Int64, chapterID: Int64) {
        self.novelID = novelID
        startChapterID = chapterID
        let override = NovelReaderSettingsStore.override(for: novelID)
        settings = override ?? NovelReaderSettingsStore.global()
        perTitle = override != nil
        profiles = NovelReaderSettingsStore.profiles()
        speaker.rate = settings.ttsRate
        speaker.voiceID = settings.ttsVoice
        speaker.onHighlight = { [weak self] id in
            self?.bridge.send(["type": "tts", "action": "highlight", "id": id ?? NSNull()])
        }
        speaker.onChapterFinished = { [weak self] in self?.speechChapterFinished() }
        sleepTimer.onFire = { [weak self] in
            self?.speaker.stop()
            self?.keepAwakeChanged()
        }
        bridge.onMessage = { [weak self] message in self?.handle(message) }
    }

    @ObservationIgnored private let startChapterID: Int64

    var chapter: NovelChapterRecord? {
        chapters.indices.contains(index) ? chapters[index] : nil
    }

    var previousChapter: NovelChapterRecord? {
        index > 0 ? chapters[index - 1] : nil
    }

    var nextChapter: NovelChapterRecord? {
        index + 1 < chapters.count ? chapters[index + 1] : nil
    }

    var site: String? {
        novel.flatMap { app?.novels.effectiveSite(sourceID: $0.sourceID, known: [$0.url]) }
    }

    /// "Ch. 48", or the chapter's own name when it has no number.
    func label(_ chapter: NovelChapterRecord?) -> String {
        guard let chapter else { return "" }
        guard chapter.number >= 0,
              novel.map({ NovelFiles.fileFormat(of: $0) == nil }) ?? true else { return chapter.name }
        let number = chapter.number == chapter.number.rounded() ? String(Int(chapter.number)) : String(chapter.number)
        return "Ch. \(number)"
    }

    /// The reading status the settings ask for: `percent`, `page` (x of y) or `timeLeft`; nil when it is `none`.
    var overlayStatus: String? {
        switch settings.status {
        case "percent": percentStatus
        case "page": pages > 0 ? "Page \(page + 1) of \(pages)" : nil
        case "timeLeft": minutesLeft.map { $0 < 1 ? "Under 1 min left" : "\($0) min left" }
        default: nil
        }
    }

    /// "Ch. 13 · 2%": the chapter and how far in it.
    private var percentStatus: String {
        let percent = "\(Int((progression * 100).rounded()))%"
        let name = label(chapter)
        return name.isEmpty ? percent : "\(name) \u{B7} \(percent)"
    }

    var statusLine: String {
        NovelReadingMath.chapterStatus(
            progression: progression,
            chapterWords: chapterWords,
            wordsPerMinute: NovelPace.wordsPerMinute
        )
    }

    // MARK: Lifecycle

    func start(app: AppModel, incognito: Bool, systemDark: Bool) async {
        guard self.app == nil else { return }
        self.app = app
        self.incognito = incognito
        self.systemDark = systemDark
        novel = try? await app.database.novel(id: novelID)
        chapters = await (try? app.database.novelChapters(novelID: novelID)) ?? []
        if let novel, app.novels.isFileBook(novel) {
            book = app.novels.books.book(for: novel)
        }
        await app.novels.refresh()
        index = chapters.firstIndex { $0.id == startChapterID } ?? 0
        guard chapter != nil else {
            loading = false
            failure = NovelFailure(message: "This chapter is missing.")
            return
        }
        keepAwakeChanged()
        pending.sheetOnOpen = NovelReaderLaunch.take()
        loadCurrent()
        await loadBookData()
        if let tab = pending.sheetOnOpen {
            pending.sheetOnOpen = nil
            extras.sheet = tab
        }
    }

    func stop() {
        loadTask?.cancel()
        appendTask?.cancel()
        sleepTimer.set(nil)
        speaker.stop()
        UIApplication.shared.isIdleTimerDisabled = false
        saveNow()
        bridge.onMessage = nil
        MediaModeStore.shared.libraryChanged()
    }

    /// The screen stays on while reading when `keepAwake` is set (and while read aloud runs).
    func keepAwakeChanged() {
        UIApplication.shared.isIdleTimerDisabled = settings.keepAwake || speaker.active
    }

    func appearanceChanged(systemDark: Bool) {
        self.systemDark = systemDark
        sendSettings()
    }

    func retry() {
        loadCurrent()
    }

    // MARK: Chapters

    private func loadCurrent() {
        guard let app, let novel, let chapter else { return }
        loadTask?.cancel()
        appendTask?.cancel()
        loading = true
        failure = nil
        content = nil
        progression = chapter.read ? 0 : chapter.progress
        loadTask = Task { [weak self] in
            do {
                let loaded: NovelChapterContent = if let self, let cached = prefetched, cached.id == chapter.id {
                    cached.content
                } else {
                    try await NovelContentLoader(hub: app.novels).load(novel: novel, chapter: chapter)
                }
                guard !Task.isCancelled, let self else { return }
                content = loaded
                chapterWords = loaded.words
                loadedWords[chapter.id ?? 0] = loaded.words
                NovelPace.recordChapter(novelID: novelID, words: loaded.words)
                loading = false
                openIfReady()
            } catch {
                guard !Task.isCancelled, let self else { return }
                loading = false
                failure = NovelFailure(error, site: site)
            }
        }
    }

    private func openIfReady() { // swiftlint:disable:this function_body_length
        guard ready, let content, let chapter, let chapterID = chapter.id else { return }
        let opening = NovelChapterOpening.of(
            name: chapter.name,
            number: chapter.number >= 0 ? chapter.number : nil,
            isBook: isBook
        )
        var message: [String: Any] = [
            "type": "open",
            "html": content.html,
            "baseUrl": content.baseURL.absoluteString,
            "chapter": chapterID,
            "title": opening.title,
            "settings": bridgeSettings,
        ]
        if !opening.kicker.isEmpty {
            message["kicker"] = opening.kicker
        }
        if let bookTitle = novel?.title {
            message["book"] = bookTitle
        }
        message["next"] = continuousActive ? NSNull() : nextCard()
        let words = chapterWordsPayload()
        message["chapters"] = words.words
        message["chapterIndex"] = index
        message["chaptersEstimated"] = words.estimated
        if let css = content.css, !css.isEmpty {
            message["css"] = css
        }
        if let locator = pending.locator {
            message["locator"] = locator
        } else if !startAtEnd, pending.progression == nil, !chapter.read, let json = chapter.locator,
                  let data = json.data(using: .utf8),
                  let locator = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            message["locator"] = locator
        }
        lastSave = Date()
        lastProgression = chapter.read ? 0 : chapter.progress
        bridge.send(message)
        loadedIDs = [chapterID]
        appendTask?.cancel()
        appending = false
        appendFailure = nil
        bridge.send(["type": "hostSelection", "on": true])
        bridge.send(["type": "continuous", "on": continuousActive])
        appendNextIfNeeded()
        prependPreviousIfNeeded()
        if speaker.active {
            requestSentences(attempt: 0)
        }
        let jump = startAtEnd ? 1.0 : pending.progression
        if let jump {
            // The reader lays the chapter out when it opens; a moment later the position can be asked for.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                self?.bridge.send(["type": "goto", "progression": jump])
            }
        }
        startAtEnd = false
        pending.locator = nil
        pending.progression = nil
        sendAnnotations()
        openedChapter()
    }

    func open(index newIndex: Int, atEnd: Bool = false, locator: [String: Any]? = nil, progression: Double? = nil) {
        guard chapters.indices.contains(newIndex) else { return }
        saveNow()
        speaker.chapterChanged()
        index = newIndex
        startAtEnd = atEnd
        pending.locator = locator
        pending.progression = progression
        self.progression = progression ?? 0
        page = 0
        pages = 0
        loadCurrent()
    }

    func openNext() {
        open(index: index + 1)
    }

    func openPrevious() {
        open(index: index - 1, atEnd: true)
    }

    /// A chapter by its zip path or url, for links inside an EPUB.
    func openChapter(href: String) -> Bool {
        let path = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first
            .map(String.init) ?? href
        guard let target = chapters.firstIndex(where: { $0.url == path }) else { return false }
        open(index: target)
        return true
    }

    func seek(to value: Double) {
        bridge.send(["type": "goto", "progression": min(1, max(0, value))])
    }

    // MARK: Settings

    private static let wpmKey = "novel_reader_wpm"

    private var bridgeSettings: [String: Any] {
        var out = settings.bridge(
            systemDark: systemDark,
            reduceMotion: UIAccessibility.isReduceMotionEnabled,
            wpm: UserDefaults.standard.integer(forKey: Self.wpmKey)
        )
        out["autoScroll"] = autoRunning ? settings.autoScroll : 0
        out["kind"] = kind
        if settings.mode == "scroll" {
            // The scroll modes show the status line natively (chapter and percent, clock, battery), not in the page.
            out["showHeader"] = false
            out["showFooter"] = false
        }
        return out
    }

    func sendSettings() {
        guard ready else { return }
        bridge.send(["type": "settings", "settings": bridgeSettings])
    }

    func settingsChanged() {
        NovelReaderSettingsStore.save(settings, novelID: novelID, perTitle: perTitle)
        if !perTitle {
            NovelReaderSettingsStore.clearOverride(for: novelID)
        }
        if autoRunning, settings.autoScroll == 0 {
            autoRunning = false
        }
        let voiceChanged = speaker.rate != settings.ttsRate || speaker.voiceID != settings.ttsVoice
        speaker.rate = settings.ttsRate
        speaker.voiceID = settings.ttsVoice
        if voiceChanged {
            speaker.restartFromCurrent()
        }
        keepAwakeChanged()
        sendSettings()
    }

    func profilesChanged() {
        NovelReaderSettingsStore.saveProfiles(profiles)
    }

    /// Auto-scroll (or the page turn every `autoPageSeconds`) on or off; on starts at speed 3 when the speed is 0.
    func toggleAuto() {
        if autoRunning {
            autoRunning = false
        } else {
            settings.autoScroll = NovelAutoScroll.startStep(saved: settings.autoScroll)
            autoRunning = true
        }
        sendSettings()
    }

    // MARK: Bridge

    // swiftlint:disable:next cyclomatic_complexity
    private func handle(_ message: [String: Any]) {
        switch message["type"] as? String {
        case "ready":
            ready = true
            openIfReady()
        case "position":
            position(message)
        case "chapterEnd":
            finishChapter()
        case "ttsSentences":
            speechSentences(message)
        case "nearEnd":
            appendNextIfNeeded()
        case "chapterActive":
            if let id = (message["chapter"] as? NSNumber)?.int64Value {
                activeChapterChanged(id)
            }
        case "chapterStart":
            if previousChapter != nil {
                openPrevious()
            }
        case "tapCentre":
            chromeVisible.toggle()
            chromeTick += 1
        case "annotate":
            annotate(message)
        case "bookmark":
            bookmark(message)
        case "searchResult":
            searchResult(message)
        case "readAloudHere":
            readAloudHere(message)
        case "linkTapped":
            link(message)
        default:
            break
        }
    }

    private func position(_ message: [String: Any]) {
        guard let locator = message["locator"] as? [String: Any],
              let progress = (locator["progression"] as? NSNumber)?.doubleValue,
              (locator["chapter"] as? NSNumber)?.int64Value == chapter?.id
        else { return }
        progression = min(1, max(0, progress))
        page = (message["page"] as? NSNumber)?.intValue ?? 0
        pages = (message["pages"] as? NSNumber)?.intValue ?? 0
        minutesLeft = (message["minutesLeft"] as? NSNumber)?.intValue
        extras.bookmarked = message["bookmarked"] as? Bool ?? false
        extras.bookPage = (message["bookPage"] as? NSNumber)?.intValue
        extras.bookPages = (message["bookPages"] as? NSNumber)?.intValue
        if let measured = (message["wpm"] as? NSNumber)?.intValue, (50 ... 1500).contains(measured) {
            UserDefaults.standard.set(measured, forKey: Self.wpmKey)
        }
        let atEnd = (pages > 0 && page >= pages - 1 && progression > 0.9) || progression >= 0.985
        save(locator: locator, markRead: atEnd)
        if continuousActive {
            if nextChapter == nil, progression >= 0.985, !finishedBook {
                finishChapter()
            }
        } else if progression > 0.6 {
            prefetchNext()
        }
    }

    private func finishChapter() {
        save(locator: nil, markRead: true, forceProgress: 1)
        if nextChapter != nil {
            openNext()
        } else {
            reachedEnd()
        }
    }

    private func link(_ message: [String: Any]) {
        guard let href = message["href"] as? String, let url = URL(string: href) else { return }
        if message["external"] as? Bool == true {
            if ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
                pendingLink = url
            }
        } else if let (id, path) = NovelReaderScheme.parseBook(url), id == novelID {
            _ = openChapter(href: path)
        }
    }

    // MARK: Saving

    @ObservationIgnored private var lastLocatorJSON: String?
    @ObservationIgnored private var lastChapterID: Int64?

    private func save(locator: [String: Any]?, markRead: Bool, forceProgress: Double? = nil) {
        guard let app, let chapterID = chapter?.id else { return }
        let now = Date()
        let elapsed = lastSave.map { min(30000, max(0, Int64(now.timeIntervalSince($0) * 1000))) } ?? 0
        lastSave = now
        let delta = progression - lastProgression
        if delta > 0, delta < 0.2 {
            NovelPace.recordReading(words: delta * Double(chapterWords), ms: elapsed)
        }
        lastProgression = progression
        if let locator, let data = try? JSONSerialization.data(withJSONObject: locator) {
            lastLocatorJSON = String(data: data, encoding: .utf8)
        }
        lastChapterID = chapterID
        guard !incognito else { return }
        let newlyRead = markRead && chapter?.read == false
        if chapters.indices.contains(index) {
            chapters[index].read = chapters[index].read || markRead
            chapters[index].progress = forceProgress ?? progression
            chapters[index].locator = markRead ? nil : lastLocatorJSON
        }
        let write = NovelProgress(
            locator: markRead ? nil : lastLocatorJSON,
            progress: forceProgress ?? progression,
            markRead: markRead,
            readMs: elapsed
        )
        let database = app.database
        let number = chapter?.number ?? -1
        let novelID = novelID
        Task {
            try? await database.saveNovelProgress(chapterID: chapterID, write)
            if newlyRead {
                await app.novelTracking.chapterRead(novelID: novelID, number: number)
            }
        }
    }

    /// Flushes the position when the reader closes or the chapter changes.
    private func saveNow() {
        guard !incognito, app != nil, lastChapterID == chapter?.id, let json = lastLocatorJSON,
              let data = json.data(using: .utf8),
              let locator = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return }
        save(locator: locator, markRead: progression >= 0.985)
    }

    /// A chapter of the continuous scroll was passed: it is read to its end.
    func finish(chapterID: Int64) {
        guard let app else { return }
        if chapter?.id == chapterID {
            save(locator: nil, markRead: true, forceProgress: 1)
            return
        }
        guard !incognito, let at = chapters.firstIndex(where: { $0.id == chapterID }) else { return }
        let newlyRead = !chapters[at].read
        chapters[at].read = true
        chapters[at].progress = 1
        chapters[at].locator = nil
        let number = chapters[at].number
        let novelID = novelID
        Task {
            try? await app.database.saveNovelProgress(
                chapterID: chapterID,
                NovelProgress(locator: nil, progress: 1, markRead: true)
            )
            if newlyRead {
                await app.novelTracking.chapterRead(novelID: novelID, number: number)
            }
        }
    }

    /// The open chapter changed without a reload (the continuous scroll): its place, not the last one's, is the one
    /// the next save is about.
    func resetPlace(for chapter: NovelChapterRecord) {
        progression = chapter.read ? 0 : chapter.progress
        lastProgression = progression
        lastLocatorJSON = nil
        lastChapterID = nil
        lastSave = Date()
        page = 0
        pages = 0
    }

    private func prefetchNext() {
        guard let app, let novel, let next = nextChapter, let id = next.id, prefetched?.id != id, prefetching != id
        else { return }
        prefetching = id
        Task { [weak self] in
            let loaded = try? await NovelContentLoader(hub: app.novels).load(novel: novel, chapter: next)
            guard let self else { return }
            if let loaded {
                prefetched = (id, loaded)
            }
            prefetching = nil
        }
    }
}

extension NovelReaderModel {
    // MARK: Read aloud

    func toggleReadAloud() {
        if speaker.active {
            speaker.stop()
        } else {
            autoRunning = false
            speaker.begin()
            requestSentences(attempt: 0)
        }
        keepAwakeChanged()
        sendSettings()
    }

    /// Asks the reader for the chapter's sentences; the reader needs a moment after `open`, so it asks again.
    func requestSentences(attempt: Int) {
        guard speaker.active, speaker.waitingForSentences, attempt < 6 else { return }
        bridge.send(["type": "tts", "action": "sentences"])
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            self?.requestSentences(attempt: attempt + 1)
        }
    }

    private func speechSentences(_ message: [String: Any]) {
        guard speaker.active, speaker.waitingForSentences,
              (message["chapter"] as? NSNumber)?.int64Value == chapter?.id,
              let items = message["sentences"] as? [[String: Any]] else { return }
        let sentences = items.compactMap { item -> NovelSentence? in
            guard let id = (item["id"] as? NSNumber)?.intValue, let text = item["text"] as? String else { return nil }
            return NovelSentence(id: id, text: text)
        }
        var start = (message["start"] as? NSNumber)?.intValue ?? 0
        if let from = extras.speakFrom {
            start = from
            extras.speakFrom = nil
        }
        speaker.load(sentences, start: sentences.firstIndex { $0.id == start } ?? 0)
    }

    /// The chapter's last sentence was read: on to the next chapter, or stop at the end of the book.
    private func speechChapterFinished() {
        save(locator: nil, markRead: true, forceProgress: 1)
        if sleepTimer.chapterFinished() {
            return
        }
        if nextChapter != nil {
            openNext()
        } else {
            speaker.stop()
            reachedEnd()
            keepAwakeChanged()
        }
    }
}
