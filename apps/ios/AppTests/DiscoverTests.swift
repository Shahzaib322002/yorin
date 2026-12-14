import Foundation
import MediaCore
import MediaRuntime
import Testing
@testable import Tachiyomi

/// Discover (batch 3): AniList catalog parsing and the client's cache and rate limit, the matcher's scoring and MAL id
/// check, the layout's persistence, the schedule's grouping and countdowns, search scopes and the onboarding rules.
struct AniListCatalogParsingTests {
    static let page = Data("""
    {"data":{"Page":{"pageInfo":{"hasNextPage":true},"media":[
      {"id":154587,"idMal":52991,"title":{"romaji":"Sousou no Frieren","english":"Frieren: Beyond Journey's End",
       "native":"葬送のフリーレン","userPreferred":"Sousou no Frieren"},"synonyms":["Frieren"],"format":"TV",
       "status":"FINISHED","episodes":28,"season":"FALL","seasonYear":2023,"startDate":{"year":2023},
       "averageScore":91,"popularity":500000,"genres":["Adventure","Drama","Fantasy"],"isAdult":false,
       "coverImage":{"extraLarge":"https://img/xl.jpg","large":"https://img/l.jpg","color":"#e4a15d"},
       "bannerImage":"https://img/banner.jpg","description":"An elf<br>mage &amp; friends.<i>Source</i>",
       "nextAiringEpisode":{"episode":29,"airingAt":1800000000}},
      {"title":{"romaji":"No id"}},
      {"id":2,"title":{"romaji":"  "},"isAdult":true,"episodes":null}
    ]}}}
    """.utf8)

    @Test func parsesABrowsePage() throws {
        let page = AniListParser.page(Self.page)
        #expect(page.hasNextPage)
        #expect(page.items.count == 2)
        let frieren = try #require(page.items.first)
        #expect(frieren.id == 154_587)
        #expect(frieren.idMal == 52991)
        #expect(frieren.title == "Sousou no Frieren")
        #expect(frieren.subtitle == "Frieren: Beyond Journey's End")
        #expect(frieren.titles == ["Sousou no Frieren", "Frieren: Beyond Journey's End", "Frieren"])
        #expect(frieren.cover == "https://img/xl.jpg")
        #expect(frieren.description == "An elf\nmage & friends.Source")
        #expect(frieren.nextEpisode == 29)
        #expect(frieren.nextAiringAt == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(frieren.factsLine() == "TV · Fall 2023 · 28 eps · ★ 91%")
        #expect(frieren.factsLine(withSeason: false) == "TV · 2023 · 28 eps · ★ 91%")
        #expect(frieren.posterCaption == "TV · ★ 91%")
        let blank = page.items[1]
        #expect(blank.title.isEmpty)
        #expect(blank.isAdult)
        #expect(blank.episodes == nil)
    }

    @Test func malformedAnswersAreEmptyNotErrors() {
        #expect(AniListParser.page(Data("not json".utf8)).items.isEmpty)
        #expect(AniListParser.page(Data(#"{"data":{}}"#.utf8)).hasNextPage == false)
        #expect(AniListParser.schedule(Data(#"{"errors":[]}"#.utf8)).entries.isEmpty)
        #expect(AniListParser.single(Data(#"{"data":{"Media":null}}"#.utf8)) == nil)
    }

    @Test func parsesScheduleAndRecommendations() {
        let schedule = Data("""
        {"data":{"Page":{"pageInfo":{"hasNextPage":false},"airingSchedules":[
          {"id":9,"episode":4,"airingAt":1700000000,"media":{"id":5,"title":{"romaji":"A"}}},
          {"id":10,"episode":5,"media":{"id":6,"title":{"romaji":"B"}}}
        ]}}}
        """.utf8)
        let (entries, more) = AniListParser.schedule(schedule)
        #expect(!more)
        #expect(entries.count == 1)
        #expect(entries.first?.airingAt == Date(timeIntervalSince1970: 1_700_000_000))
        let recommendations = Data("""
        {"data":{"Media":{"recommendations":{"nodes":[{"mediaRecommendation":{"id":7,"title":{"romaji":"C"}}},
        {"mediaRecommendation":null}]}}}}
        """.utf8)
        #expect(AniListParser.recommendations(recommendations).map(\.id) == [7])
    }

    @Test func browseBodyLeavesUnsetFiltersOutAndHidesAdult() throws {
        let body = AniListQueries.browse(CatalogQuery(sort: .score, genre: "Drama"), page: 2, perPage: 30)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let variables = try #require(json["variables"] as? [String: Any])
        #expect(variables["sort"] as? [String] == ["SCORE_DESC"])
        #expect(variables["genre"] as? String == "Drama")
        #expect(variables["isAdult"] as? Bool == false)
        #expect(variables["season"] == nil)
        let adult = AniListQueries.browse(CatalogQuery(adult: true), page: 1, perPage: 20)
        let adultVariables = try #require(
            try (JSONSerialization.jsonObject(with: adult) as? [String: Any])?["variables"] as? [String: Any]
        )
        #expect(adultVariables["isAdult"] == nil)
        // The same request always gives the same cache key.
        #expect(AniListCatalogClient.cacheKey(body) == AniListCatalogClient.cacheKey(
            AniListQueries.browse(CatalogQuery(sort: .score, genre: "Drama"), page: 2, perPage: 30)
        ))
    }

    @Test func seasonOfDate() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let november = Date(timeIntervalSince1970: 1_795_000_000) // Nov 2026
        let fall = AniListQueries.season(of: november, calendar: calendar)
        #expect(fall.0 == .fall)
        #expect(fall.1 == 2026)
        let march = Date(timeIntervalSince1970: 1_773_000_000) // Mar 2026
        #expect(AniListQueries.season(of: march, calendar: calendar).0 == .winter)
    }
}

/// A transport that answers from a script and counts calls.
private final class ScriptedTransport: @unchecked Sendable {
    var responses: [AniListResponse]
    var calls = 0
    private let lock = NSLock()

    init(_ responses: [AniListResponse]) {
        self.responses = responses
    }

    func next() -> AniListResponse {
        lock.withLock {
            calls += 1
            return responses.count > 1 ? responses.removeFirst() : responses[0]
        }
    }
}

private final class Clock: @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 1_000_000)
}

struct AniListCatalogClientTests {
    private static let ok = AniListResponse(status: 200, body: AniListCatalogParsingTests.page)

    private func client(_ transport: ScriptedTransport, clock: Clock) -> AniListCatalogClient {
        AniListCatalogClient(
            transport: { _ in transport.next() },
            cache: MemoryCatalogCache(),
            now: { clock.now },
            sleep: { clock.now.addTimeInterval($0) },
            gap: 0
        )
    }

    @Test func cachesForSixHours() async throws {
        let transport = ScriptedTransport([Self.ok])
        let clock = Clock()
        let client = client(transport, clock: clock)
        _ = try await client.browse(CatalogQuery())
        clock.now.addTimeInterval(5 * 3600)
        _ = try await client.browse(CatalogQuery())
        #expect(transport.calls == 1)
        clock.now.addTimeInterval(2 * 3600)
        _ = try await client.browse(CatalogQuery())
        #expect(transport.calls == 2)
    }

    @Test func rateLimitServesStaleAndBlocks() async throws {
        let limited = AniListResponse(status: 429, retryAfter: "120", body: Data())
        let transport = ScriptedTransport([Self.ok, limited])
        let clock = Clock()
        let client = client(transport, clock: clock)
        _ = try await client.browse(CatalogQuery())
        clock.now.addTimeInterval(7 * 3600)
        // Stale but present: served instead of failing.
        let stale = try await client.browse(CatalogQuery())
        #expect(stale.items.count == 2)
        #expect(transport.calls == 2)
        // Blocked: nothing cached for this query, so it fails without asking AniList again.
        await #expect(throws: AniListRateLimited.self) {
            _ = try await client.browse(CatalogQuery(sort: .score))
        }
        #expect(transport.calls == 2)
    }

    @Test func shortRetryAfterIsSatOutOnce() async throws {
        let limited = AniListResponse(status: 429, retryAfter: "2", body: Data())
        let transport = ScriptedTransport([limited, Self.ok])
        let client = client(transport, clock: Clock())
        let page = try await client.browse(CatalogQuery())
        #expect(page.items.count == 2)
        #expect(transport.calls == 2)
    }

    @Test func notFoundIsEmpty() async throws {
        let transport = ScriptedTransport([AniListResponse(status: 404, body: Data())])
        let client = client(transport, clock: Clock())
        #expect(try await client.recommendations(id: 1).isEmpty)
    }
}

/// A source with fixed search results and MAL ids.
private struct FakeSource: MatchableSource {
    let id: Int64
    let name: String
    var results: [String: [MediaItem]] = [:]
    var malIDs: [String: Int] = [:]

    func search(_ query: String) async throws -> [MediaItem] {
        results[query] ?? results["*"] ?? []
    }

    func malID(url: String) async throws -> Int? {
        malIDs[url]
    }
}

struct CatalogMatcherTests {
    static func item(_ title: String, url: String, year: String? = nil, type: String? = nil) -> MediaItem {
        var json: [String: JSONValue] = ["title": .string(title), "url": .string(url)]
        if let year {
            json["year"] = .string(year)
        }
        if let type {
            json["type"] = .string(type)
        }
        return MediaItem(json: .object(json))
    }

    static let frieren = CatalogMedia(
        id: 154_587,
        idMal: 52991,
        romaji: "Sousou no Frieren",
        english: "Frieren: Beyond Journey's End",
        format: "TV",
        seasonYear: 2023,
        year: 2023
    )

    @Test func scoresTitleYearSeasonAndFormat() {
        let media = Self.frieren
        #expect(CatalogMatchScoring
            .score(media, Self.item("Frieren: Beyond Journey's End", url: "/a", year: "2023")) == 100)
        // Two years apart costs 35.
        #expect(CatalogMatchScoring.score(media, Self.item("Sousou no Frieren", url: "/a", year: "2021")) == 65)
        // A second season against the first.
        #expect(CatalogMatchScoring.score(media, Self.item("Sousou no Frieren Season 2", url: "/a")) < 70)
        // A movie for a series.
        #expect(CatalogMatchScoring.score(media, Self.item("Sousou no Frieren", url: "/a", type: "Movie")) == 90)
    }

    @Test func readsSeasonNumbers() {
        #expect(CatalogMatchScoring.seasonNumber("Mob Psycho 100 Season 3") == 3)
        #expect(CatalogMatchScoring.seasonNumber("Kusuriya no Hitorigoto 2nd Season") == 2)
        #expect(CatalogMatchScoring.seasonNumber("Attack on Titan Part 2") == 2)
        #expect(CatalogMatchScoring.seasonNumber("Overlord III") == 3)
        #expect(CatalogMatchScoring.seasonNumber("Frieren") == nil)
    }

    @Test func queriesSkipRepeats() {
        var media = Self.frieren
        media.userPreferred = "Sousou no Frieren"
        media.synonyms = ["sousou no frieren", "Frieren"]
        #expect(CatalogMatchScoring.queries(media) == [
            "Sousou no Frieren", "Frieren: Beyond Journey's End", "Frieren",
        ])
    }

    @Test func malIDDecides() {
        let media = Self.frieren
        #expect(CatalogMatchScoring.accepts(media, score: 61, sourceMalID: 52991))
        #expect(!CatalogMatchScoring.accepts(media, score: 100, sourceMalID: 1))
        #expect(!CatalogMatchScoring.accepts(media, score: 80, sourceMalID: nil))
        #expect(CatalogMatchScoring.accepts(media, score: 88, sourceMalID: nil))
    }

    @Test func differentMalIDRejectsAPerfectTitle() async {
        let source = FakeSource(
            id: 1,
            name: "Wrong",
            results: ["*": [Self.item("Sousou no Frieren", url: "/wrong", year: "2023")]],
            malIDs: ["/wrong": 999]
        )
        #expect(await CatalogMatchScoring.findBest(Self.frieren, sources: [source]) == nil)
    }

    @Test func verifiedBeatsHigherUnverified() async throws {
        let unverified = FakeSource(
            id: 1,
            name: "NoIDs",
            results: ["*": [Self.item("Sousou no Frieren", url: "/a", year: "2023")]]
        )
        let verified = FakeSource(
            id: 2,
            name: "TestMedia",
            results: ["*": [Self.item("Frieren Beyond Journeys End TV", url: "/b")]],
            malIDs: ["/b": 52991]
        )
        let match = try #require(await CatalogMatchScoring.findBest(Self.frieren, sources: [unverified, verified]))
        #expect(match.sourceID == 2)
        #expect(match.verified)
        #expect(match.url == "/b")
    }
}

struct DiscoverLayoutTests {
    @Test func newRowsGoNextToTheirDefaultNeighbour() {
        let available = DiscoverLayout.defaultOrder + ["source:7"]
        // Stored before "because" existed, with Popular moved to the top.
        let stored = ["popular", "featured", "continue", "trending", "season", "airing_today", "top_rated", "gone"]
        let ordered = DiscoverLayout.ordered(stored: stored, available: available)
        #expect(ordered == [
            "popular", "featured", "continue", "trending", "season", "airing_today", "because", "top_rated", "genres",
            "source:7",
        ])
        #expect(DiscoverLayout.ordered(stored: [], available: available) == available)
    }

    @Test func hiddenRowsAndMoves() {
        let available = DiscoverLayout.defaultOrder
        let visible = DiscoverLayout.visible(stored: [], hidden: ["featured", "genres"], available: available)
        #expect(!visible.contains("featured"))
        #expect(visible.first == "continue")
        let moved = DiscoverLayout.move(available, from: IndexSet(integer: 0), to: 3)
        #expect(Array(moved.prefix(3)) == ["continue", "trending", "featured"])
        #expect(DiscoverLayout.toggle(["a"], "a").isEmpty)
        #expect(DiscoverLayout.sourceID(of: "source:42") == 42)
        #expect(DiscoverLayout.sourceID(of: "trending") == nil)
        #expect(DiscoverLayout.decode(" a, b,,c ") == ["a", "b", "c"])
    }

    @MainActor
    @Test func preferencesPersistAndReset() throws {
        let suite = "discover-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = DiscoverPreferences(defaults: defaults)
        #expect(preferences.order.isEmpty)
        #expect(!preferences.adult)
        #expect(preferences.browseSegment == 0)
        preferences.order = ["popular", "featured"]
        preferences.hidden = ["genres"]
        preferences.browseSegment = 1
        preferences.adult = true
        let reloaded = DiscoverPreferences(defaults: defaults)
        #expect(reloaded.order == ["popular", "featured"])
        #expect(reloaded.hidden == ["genres"])
        #expect(reloaded.browseSegment == 1)
        #expect(reloaded.adult)
        #expect(defaults.string(forKey: "pref_discover_order") == "popular,featured")
        reloaded.resetLayout()
        let reset = DiscoverPreferences(defaults: defaults)
        #expect(reset.order.isEmpty)
        #expect(reset.hidden.isEmpty)
        #expect(reset.adult)
    }

    @Test func sourceLatestPrefersALatestRow() throws {
        func section(_ title: String, id: String?) -> MediaHomeSection {
            var json: [String: JSONValue] = [
                "title": .string(title),
                "items": .array([.object(["title": .string("X"), "url": .string("/x")])]),
            ]
            if let id {
                json["id"] = .string(id)
            }
            return MediaHomeSection(json: .object(json))
        }
        let latest = try #require(SourceLatest.pick(
            [section("Trending", id: "trending"), section("Recently updated", id: nil)],
            sourceID: 3
        ))
        #expect(latest.title == "Recently updated")
        #expect(SourceLatest.pick([section("Top", id: "top")], sourceID: 3)?.rowID == "top")
        #expect(SourceLatest.pick([], sourceID: 3) == nil)
    }

    @Test func seedsAreFinishedOrHighlyScored() {
        let entries = [
            DiscoverSeeds.Candidate(mediaID: 1, title: "Done", seen: 12, total: 12, lastSeen: 100, dateAdded: 0),
            DiscoverSeeds.Candidate(mediaID: 2, title: "Loved", seen: 3, total: 12, lastSeen: 300, dateAdded: 0),
            DiscoverSeeds.Candidate(mediaID: 3, title: "Meh", seen: 3, total: 12, lastSeen: 400, dateAdded: 0),
            DiscoverSeeds.Candidate(mediaID: 4, title: "No id", seen: 5, total: 5, lastSeen: 500, dateAdded: 0),
        ]
        let seeds = DiscoverSeeds.pick(entries, anilistIDs: [1: 11, 2: 22, 3: 33], scores: [2: 9, 3: 6])
        #expect(seeds.map(\.title) == ["Loved", "Done"])
        #expect(seeds.map(\.anilistID) == [22, 11])
    }
}

struct ScheduleModelTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func entry(_ id: Int, hour: Int, minute: Int = 0) -> AiringEntry {
        let day = Date(timeIntervalSince1970: 1_795_000_000)
        let start = calendar.startOfDay(for: day)
        return AiringEntry(
            id: id,
            episode: id,
            airingAt: start.addingTimeInterval(TimeInterval(hour * 3600 + minute * 60)),
            media: CatalogMedia(id: id * 10, romaji: "Show \(id)")
        )
    }

    @Test func weekIsYesterdayPlusSixDays() {
        let today = Date(timeIntervalSince1970: 1_795_000_000)
        let week = ScheduleModel.week(today: today, calendar: calendar)
        #expect(week.count == 7)
        #expect(week[1] == calendar.startOfDay(for: today))
        #expect(week[0] == calendar.date(byAdding: .day, value: -1, to: week[1]))
    }

    @Test func groupsIntoPartsOfTheDay() {
        let entries = [entry(3, hour: 19), entry(1, hour: 3), entry(2, hour: 12), entry(4, hour: 11, minute: 59)]
        let groups = ScheduleModel.group(entries, libraryOnly: false, library: [], calendar: calendar)
        #expect(groups.map(\.part) == [.morning, .afternoon, .evening])
        #expect(groups[0].entries.map(\.id) == [1, 4])
        let mine = ScheduleModel.group(entries, libraryOnly: true, library: [20], calendar: calendar)
        #expect(mine.map(\.part) == [.afternoon])
    }

    @Test func liveForThirtyMinutesThenAired() {
        let at = Date(timeIntervalSince1970: 10000)
        #expect(ScheduleModel.status(at, now: at.addingTimeInterval(-1)) == .upcoming)
        #expect(ScheduleModel.status(at, now: at) == .live)
        #expect(ScheduleModel.status(at, now: at.addingTimeInterval(29 * 60)) == .live)
        #expect(ScheduleModel.status(at, now: at.addingTimeInterval(30 * 60)) == .aired)
        #expect(ScheduleModel.countdown(at, now: at.addingTimeInterval(-(2 * 3600 + 14 * 60))) == "in 2h 14m")
        #expect(ScheduleModel.countdown(at, now: at) == nil)
    }

    @Test func opensAtTheFirstLiveOrUpcoming() {
        let entries = [entry(1, hour: 3), entry(2, hour: 9), entry(3, hour: 20)]
        let groups = ScheduleModel.group(entries, libraryOnly: false, library: [], calendar: calendar)
        let now = entries[1].airingAt.addingTimeInterval(10 * 60)
        #expect(ScheduleModel.firstUpcoming(groups, now: now)?.id == 2)
        #expect(ScheduleModel.firstUpcoming(groups, now: entries[2].airingAt.addingTimeInterval(3600)) == nil)
        #expect(ScheduleModel.todayOrder(entries, now: now).map(\.id) == [2, 3, 1])
        #expect(ScheduleModel.posterCaption(entries[1], now: now) == "E2 · LIVE")
        #expect(ScheduleModel.posterCaption(entries[2], now: now).hasPrefix("E3 · in "))
        #expect(ScheduleModel.reminderKey(entries[0]) == "10:1")
    }
}

struct SearchScopeAndOnboardingTests {
    @MainActor @Test func scopeDefaultsToTheMode() {
        #expect(SearchScope.default(for: .manga) == .manga)
        #expect(SearchScope.default(for: .anime) == .anime)
        #expect(SearchScope.default(for: .moviesTV) == .moviesTV)
        #expect(SearchScope.default(for: .novels) == .novels)
        for mode in MediaMode.allCases {
            #expect(SearchScopeState(mode: mode).scope == .default(for: mode))
            #expect(SearchScopeState(mode: mode).scope != .all)
        }
        #expect(SearchScope.available(modes: [.manga, .anime, .moviesTV]) == [.all, .manga, .anime, .moviesTV])
        #expect(SearchScope.all.includesManga && SearchScope.all.includesAnime)
        #expect(!SearchScope.anime.includesManga)
        #expect(SearchScope.allCases.map(\.title) == ["All", "Manga", "Anime", "Movies & TV", "Books"])
    }

    @Test func eachScopeShowsOnlyItsTypes() {
        #expect(SearchScope.all.sections == Set(UnifiedSearch.Section.allCases))
        #expect(SearchScope.moviesTV.sections == [.library, .movies, .shows])
        #expect(SearchScope.anime.sections == [.library, .anime])
        #expect(SearchScope.manga.sections == [.library, .manga])
    }

    @MainActor
    @Test func searchTabOpensOnTheModesKindAndASectionsSearchIsLocked() {
        let tab = SearchScopeState(mode: .anime)
        #expect(tab.scope == .anime)
        #expect(!tab.locked)
        let section = SearchScopeState(mode: .moviesTV, locked: true)
        #expect(section.scope == .moviesTV)
        #expect(section.locked)
    }

    @MainActor
    @Test func queryCarriesOverBetweenScopes() {
        let state = SearchScopeState(mode: .anime)
        state.query = "frieren"
        state.scope = .all
        #expect(state.query == "frieren")
    }

    @Test func onboardingAfterWhatsNewAndOnlyInMediaModes() {
        #expect(MediaOnboardingRules(mode: .anime, onboarded: false).showsSheet)
        #expect(!MediaOnboardingRules(mode: .manga, onboarded: false).showsSheet)
        #expect(!MediaOnboardingRules(mode: .anime, onboarded: true).showsSheet)
        #expect(!MediaOnboardingRules(mode: .moviesTV, onboarded: false, whatsNewShowing: true).showsSheet)
        #expect(!MediaOnboardingRules(mode: .anime, onboarded: false, welcomeHidden: false).showsSheet)
    }

    @Test func coachWaitsForEverythingElse() {
        #expect(MediaOnboardingRules(mode: .manga, onboarded: false).showsCoach)
        #expect(!MediaOnboardingRules(mode: .anime, onboarded: false).showsCoach)
        #expect(MediaOnboardingRules(mode: .anime, onboarded: true).showsCoach)
        #expect(!MediaOnboardingRules(mode: .anime, onboarded: true, coachShown: true).showsCoach)
        #expect(!MediaOnboardingRules(featureEnabled: false, mode: .manga, onboarded: true).showsCoach)
        #expect(!MediaOnboardingRules(mode: .manga, onboarded: true, sheetShowing: true).showsCoach)
    }

    @Test func planMessages() {
        #expect(PlanResult.added.message("Frieren") == "Added Frieren to Plan to watch")
        #expect(PlanResult.already.message("Frieren") == "Frieren is already in your library")
    }
}
