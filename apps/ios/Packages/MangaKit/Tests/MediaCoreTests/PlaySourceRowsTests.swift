import MediaCore
import Testing

struct PlaySourceRowsTests {
    private let choices: [PlaySourceRows.Choice] = [
        .init(key: "addons", name: "Stremio add-ons", kind: .stremio),
        .init(key: "addon:a", name: "Anichi", kind: .cloudStream),
        .init(key: "addon:b", name: "AnimeUnity", kind: .cloudStream),
        .init(key: "source:1", name: "HiAnime", kind: .extensionSource),
        .init(key: "source:2", name: "Gotaku", kind: .aniyomi),
        .init(key: "source:1", name: "HiAnime", kind: .extensionSource),
    ]

    @Test func keepsMenuOrderWithoutPlainAddonsOrRepeats() {
        let rows = PlaySourceRows.rows(choices: choices, current: nil)
        #expect(rows.map(\.id) == ["addon:a", "addon:b", "source:1", "source:2"])
        #expect(rows.allSatisfy { !$0.isCurrent })
    }

    @Test func currentComesFirst() {
        let rows = PlaySourceRows.rows(choices: choices, current: "source:2")
        #expect(rows.map(\.id) == ["source:2", "addon:a", "addon:b", "source:1"])
        #expect(rows[0].isCurrent && rows[0].caption == "Current source")
    }

    @Test func captions() {
        let rows = PlaySourceRows.rows(choices: choices, current: nil)
        #expect(rows[0].caption == "Found by title")
        #expect(rows[2].caption == "Matched through AniList")
        #expect(PlaySourceRows.rows(choices: choices, current: nil, anime: false)[2]
            .caption == "Searches for this title")
    }

    @Test func plainAddonsAsCurrentPromotesNothing() {
        #expect(PlaySourceRows.rows(choices: choices, current: "addons").map(\.id).first == "addon:a")
    }
}
