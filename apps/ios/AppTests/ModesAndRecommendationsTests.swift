import Foundation
import Testing
import YorinAccount
@testable import Tachiyomi

struct ModeFlagsTests {
    private let defaultFlags = ModeFlags(media: true, novels: false, hidden: [])

    @Test func `default state has manga, anime and movies on`() {
        #expect(defaultFlags.onModes == [.manga, .anime, .moviesTV])
    }

    @Test func `turning one media mode off keeps the feature on for the other`() throws {
        let next = try #require(defaultFlags.setting(.anime, on: false))
        #expect(next.media)
        #expect(next.isOn(.moviesTV))
        #expect(!next.isOn(.anime))
    }

    @Test func `both media modes off turns the feature off`() throws {
        let one = try #require(defaultFlags.setting(.anime, on: false))
        let both = try #require(one.setting(.moviesTV, on: false))
        #expect(!both.media)
        #expect(both.onModes == [.manga])
    }

    @Test func `turning anime on from feature off leaves movies off`() throws {
        let off = ModeFlags(media: false, novels: false, hidden: [])
        let next = try #require(off.setting(.anime, on: true))
        #expect(next.media)
        #expect(next.isOn(.anime))
        #expect(!next.isOn(.moviesTV))
    }

    @Test func `books follow the novels flag`() throws {
        let on = try #require(defaultFlags.setting(.novels, on: true))
        #expect(on.novels && on.isOn(.novels))
        let off = try #require(on.setting(.novels, on: false))
        #expect(!off.novels)
    }

    @Test func `manga turns off by hiding and on again`() throws {
        let off = try #require(defaultFlags.setting(.manga, on: false))
        #expect(off.hidden == [.manga])
        #expect(off.media)
        let on = try #require(off.setting(.manga, on: true))
        #expect(on == defaultFlags)
    }

    @Test func `the last mode stays on`() throws {
        var flags = defaultFlags
        flags = try #require(flags.setting(.anime, on: false))
        flags = try #require(flags.setting(.moviesTV, on: false))
        #expect(flags.onModes == [.manga])
        #expect(!flags.canTurnOff(.manga))
        #expect(flags.setting(.manga, on: false) == nil)
    }

    @Test func `the last mode can be books`() throws {
        var flags = ModeFlags(media: false, novels: true, hidden: [.manga])
        #expect(flags.onModes == [.novels])
        #expect(flags.setting(.novels, on: false) == nil)
        flags = try #require(flags.setting(.manga, on: true))
        #expect(flags.setting(.novels, on: false) != nil)
    }

    @Test func `a mode that is on is not hidden`() throws {
        let hidden = ModeFlags(media: true, novels: false, hidden: [.anime, .novels])
        let next = try #require(hidden.setting(.anime, on: true))
        #expect(!next.hidden.contains(.anime))
        let books = try #require(hidden.setting(.novels, on: true))
        #expect(!books.hidden.contains(.novels))
    }

    @Test func `books on but hidden count as off`() {
        let legacy = ModeFlags(media: true, novels: true, hidden: [.novels])
        #expect(!legacy.isOn(.novels))
        let fixed = legacy.normalized
        #expect(!fixed.novels && fixed.hidden.isEmpty)
        #expect(fixed.onModes == legacy.onModes)
    }

    @Test func `normalizing turns off a feature whose modes are both hidden`() {
        let legacy = ModeFlags(media: true, novels: false, hidden: [.anime, .moviesTV])
        #expect(!legacy.normalized.media)
        let empty = ModeFlags(media: false, novels: false, hidden: [.manga])
        #expect(empty.normalized.onModes == [.manga])
    }

    @Test func `the media feature switch un-hides both modes and keeps one mode on`() throws {
        let hidden = ModeFlags(media: false, novels: false, hidden: [.anime, .moviesTV])
        let on = try #require(hidden.settingMedia(on: true))
        #expect(on.isOn(.anime) && on.isOn(.moviesTV))
        let onlyMedia = ModeFlags(media: true, novels: false, hidden: [.manga])
        #expect(onlyMedia.settingMedia(on: false) == nil)
        #expect(defaultFlags.settingMedia(on: false)?.onModes == [.manga])
    }

    @Test func `setting a mode to its current state changes nothing`() {
        #expect(defaultFlags.setting(.manga, on: true) == defaultFlags)
    }
}

struct RecommendationListTests {
    private func rec(
        _ id: String, kind: String = "manga", seen: Bool = false, minutesAgo: Double
    ) -> AccountRecommendation {
        AccountRecommendation(
            id: id,
            sender: "a",
            recipient: "b",
            kind: kind,
            item: SharedTitle(title: id, itemKey: "\(kind == "manga" ? "manga" : "media"):1"),
            seen: seen,
            createdAt: Date(timeIntervalSince1970: 1_000_000 - minutesAgo * 60)
        )
    }

    private var inbox: [AccountRecommendation] {
        [
            rec("old-manga", seen: true, minutesAgo: 500),
            rec("new-anime", kind: "anime", minutesAgo: 30),
            rec("new-manga", minutesAgo: 10),
            rec("seen-movie", kind: "movie", seen: true, minutesAgo: 100),
            rec("new-tv", kind: "tv", minutesAgo: 60),
        ]
    }

    @Test func `groups new and earlier, newest first`() {
        let list = RecommendationList(inbox)
        #expect(list.new.map(\.id) == ["new-manga", "new-anime", "new-tv"])
        #expect(list.earlier.map(\.id) == ["seen-movie", "old-manga"])
    }

    @Test func `counts per type and hides empty chips`() {
        let list = RecommendationList(inbox)
        #expect(list.counts[.all] == 5)
        #expect(list.counts[.manga] == 2)
        #expect(list.counts[.anime] == 1)
        #expect(list.counts[.moviesTV] == 2)
        #expect(list.filters == [.all, .anime, .manga, .moviesTV])
    }

    @Test func `filter keeps one type and the counts of all`() {
        let list = RecommendationList(inbox, filter: .moviesTV)
        #expect(list.new.map(\.id) == ["new-tv"])
        #expect(list.earlier.map(\.id) == ["seen-movie"])
        #expect(list.counts[.all] == 5)
    }

    @Test func `dismissed ones leave the lists and the counts`() {
        let list = RecommendationList(inbox, dismissed: ["new-manga", "old-manga"])
        #expect(list.counts[.all] == 3)
        #expect(list.counts[.manga] == nil)
        #expect(!list.filters.contains(.manga))
        #expect(!list.new.contains { $0.id == "new-manga" })
    }

    @Test func `books count under their own chip`() {
        let list = RecommendationList([rec("b", kind: "book", minutesAgo: 1)])
        #expect(list.counts[.books] == 1)
        #expect(list.filters == [.all, .books])
    }

    @Test func `dismissed ids are stored`() throws {
        let suite = "dismissed-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        DismissedRecommendations.add("x", defaults)
        DismissedRecommendations.add("y", defaults)
        #expect(DismissedRecommendations.load(defaults) == ["x", "y"])
    }
}
