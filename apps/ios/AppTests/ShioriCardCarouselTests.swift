import CoreGraphics
import Foundation
import Testing
@testable import Tachiyomi

/// CARD_SPEC §13, §14, §16: the whole collection (Mine · Everyone) and the carousel pager.
struct ShioriCardCarouselTests {
    private static let utc = TimeZone(identifier: "UTC") ?? .gmt

    private static func card(
        _ id: String,
        owner: String,
        serial: Int,
        season: Int = 1,
        grade: CardGrade = .rare,
        series: String = "One Piece"
    ) -> ShioriCard {
        var card = ShioriCardsTests.card(
            id,
            grade: grade,
            owner: owner,
            series: series,
            serial: serial,
            minutesAgo: Double(1000 - serial)
        )
        card.season = season
        return card
    }

    /// Mine (u1) and Riku's (u2) cards, interleaved by serial.
    private static let album = [
        card("m1", owner: "u1", serial: 1, grade: .common, series: "Zeta"),
        card("f2", owner: "u2", serial: 2, grade: .mythic, series: "alpha"),
        card("m3", owner: "u1", serial: 3, grade: .epic, series: "Beta"),
        card("f4", owner: "u2", serial: 4, season: 2, grade: .rare, series: "Beta"),
        card("m5", owner: "u1", serial: 5, season: 2, grade: .mythic, series: "alpha"),
    ]

    private static func ids(
        _ scope: CardCollectionScope,
        sort: CardAlbumSort = .newest,
        filter: CardAlbumFilter = CardAlbumFilter()
    ) -> [String] {
        let names = ["u1": "You", "u2": "Riku"]
        return CardAlbum.collection(
            scope.cards(album, me: "u1"),
            filter: filter,
            sort: sort,
            zone: utc,
            ownerName: { names[$0] ?? "?" }
        ).flatMap { $0.cards.map(\.id) }
    }

    // MARK: Mine · Everyone

    @Test func everyoneIsTheWholeArenaInSerialOrder() {
        #expect(Self.ids(.mine) == ["m5", "m3", "m1"])
        #expect(Self.ids(.everyone) == ["m5", "f4", "m3", "f2", "m1"])
        // Oldest: the oldest season first, lowest serial first.
        #expect(Self.ids(.everyone, sort: .oldest) == ["m1", "f2", "m3", "f4", "m5"])
        #expect(Self.ids(.mine, sort: .oldest) == ["m1", "m3", "m5"])
    }

    @Test func everyoneSortsByGradeSeriesAndOwner() {
        // Seasons stay sections (2 first); inside, the sort.
        #expect(Self.ids(.everyone, sort: .grade) == ["m5", "f4", "f2", "m3", "m1"])
        #expect(Self.ids(.everyone, sort: .series) == ["m5", "f4", "f2", "m3", "m1"])
        // Owner by name: Riku before You; ties newest first.
        #expect(Self.ids(.everyone, sort: .owner) == ["f4", "m5", "f2", "m3", "m1"])
        #expect(CardAlbumSort.offered(.mine) == [.newest, .oldest, .grade, .series])
        #expect(CardAlbumSort.offered(.everyone).contains(.owner))
    }

    @Test func filtersApplyToEveryone() {
        var filter = CardAlbumFilter()
        filter.grades = [.mythic]
        #expect(Self.ids(.everyone, filter: filter) == ["m5", "f2"])
        filter.owner = "u2"
        #expect(Self.ids(.everyone, filter: filter) == ["f2"])
        #expect(Self.ids(.mine, filter: filter).isEmpty)
    }

    @Test func scopeIsRememberedPerDevice() throws {
        let defaults = try #require(UserDefaults(suiteName: "cards-scope-\(UUID().uuidString)"))
        #expect(CardCollectionScope(rawValue: defaults.string(forKey: CardCollectionScope.key) ?? "mine") == .mine)
        defaults.set(CardCollectionScope.everyone.rawValue, forKey: CardCollectionScope.key)
        #expect(CardCollectionScope(rawValue: defaults.string(forKey: CardCollectionScope.key) ?? "") == .everyone)
        #expect(CardCollectionScope.everyone.heading == "Everyone's cards")
    }

    // MARK: Carousel

    @Test func pagerCaptionShowsThePositionAndOwner() {
        let pager = CardPager(ids: ["a", "b", "c"])
        #expect(pager.caption(2, owner: "Riku") == "3 of 3 · Riku")
        #expect(CardPager(ids: ["a"]).caption(0, owner: "You") == "You")
    }

    @Test func prefetchWindowIsTheCurrentCardAndTwoEachSide() {
        let pager = CardPager(ids: ["a", "b", "c", "d", "e", "f", "g"])
        #expect(pager.prefetchWindow(3) == [3, 4, 2, 5, 1])
        #expect(pager.prefetchWindow(0) == [0, 1, 2])
        #expect(pager.prefetchWindow(6) == [6, 5, 4])
        #expect(pager.prefetchWindow(99) == [6, 5, 4])
        #expect(CardPager(ids: ["a"]).prefetchWindow(0) == [0])
        #expect(CardPager(ids: []).prefetchWindow(0).isEmpty)
    }

    @Test func loaderStartsMissingAndCancelsFarLoads() {
        let plan = CardCarouselLoader.plan(
            window: ["c", "d", "b", "e", "a"],
            loading: ["a", "x", "y"],
            loaded: ["b"]
        )
        #expect(plan.start == ["c", "d", "e"])
        #expect(plan.cancel == ["x", "y"])
    }

    @Test func carouselGeometryPeeksTheNeighbours() {
        #expect(CardCarousel.cardWidth(400) == 344)
        #expect(CardCarousel.cardWidth(1000) == 420)
        #expect(CardCarousel.distance(midX: 200, center: 200, cardWidth: 344) == 0)
        #expect(CardCarousel.distance(midX: 544, center: 200, cardWidth: 344) == 1)
        #expect(CardCarousel.distance(midX: 2000, center: 200, cardWidth: 344) == 1)
        #expect(CardCarousel.scale(0) == 1)
        #expect(abs(CardCarousel.scale(1) - 0.9) < 0.0001)
        #expect(abs(CardCarousel.opacity(1) - 0.65) < 0.0001)
    }

    /// Until a card's full images are in, the carousel shows its album thumbnail (no entry);
    /// then the full images, and only the centred card asks for its GIF.
    @MainActor
    @Test func thumbnailUntilTheFullImagesArrive() async {
        let cards = (1 ... 6).map { Self.card("c\($0)", owner: "u1", serial: $0) }
        var requests: [(String, Bool)] = []
        var gate: CheckedContinuation<Void, Never>?
        let loader = CardCarouselLoader(
            fetch: { card, animated in
                requests.append((card.id, animated))
                if card.id == "c3" {
                    await withCheckedContinuation { gate = $0 }
                }
                return CardImages()
            },
            lookup: { id in cards.first { $0.id == id } }
        )
        loader.update(ids: cards.map(\.id), index: 2)
        #expect(loader.images["c3"] == nil)
        #expect(loader.loading == ["c1", "c2", "c3", "c4", "c5"])
        for _ in 0 ..< 50 where loader.images.count < 4 {
            await Task.yield()
        }
        #expect(loader.images["c3"] == nil) // still the thumbnail
        #expect(loader.images["c4"] != nil)
        #expect(requests.first { $0.0 == "c3" }?.1 == true)
        #expect(requests.first { $0.0 == "c4" }?.1 == false)
        gate?.resume()
        for _ in 0 ..< 50 where loader.images["c3"] == nil {
            await Task.yield()
        }
        #expect(loader.images["c3"] != nil)
        // Far away: c1…c3 leave the window; nothing of theirs is loading.
        loader.update(ids: cards.map(\.id), index: 5)
        #expect(loader.loading.isSubset(of: ["c4", "c5", "c6"]))
        #expect(loader.images.count <= CardCarouselLoader.memoryLimit)
    }

    // MARK: Album grid

    /// The hub's cells are sized from the width alone (never from a thumbnail), 5:7 cards in
    /// 104–160 pt columns, and the rows keep their ids while the order holds.
    @Test func albumGridSizesCellsFromTheWidth() {
        let phone = CardAlbumGrid(width: 370) // 402 pt wide, 16 pt margins
        #expect(phone.columns == 3)
        #expect(phone.cellWidth == 115)
        #expect(phone.cardHeight == 161)
        #expect(CardAlbumGrid(width: 288).columns == 2)
        let wide = CardAlbumGrid(width: 868)
        #expect(wide.columns == 7)
        #expect(wide.cellWidth <= CardAlbumGrid.maxCell)
        #expect(CardAlbumGrid(width: 0) == CardAlbumGrid(width: CardAlbumGrid.fallbackWidth))

        let cards = (0 ..< 7).map { Self.card("c\($0)", owner: "u1", serial: $0) }
        let rows = phone.rows(cards)
        #expect(rows.map(\.id) == ["c0", "c3", "c6"])
        #expect(rows.map(\.cards.count) == [3, 3, 1])
        #expect(phone.rows([]).isEmpty)
    }
}
