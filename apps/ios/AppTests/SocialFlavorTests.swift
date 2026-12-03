import Testing
@testable import Tachiyomi

/// The social seam in a Friends build (the test host is the YorinFriends target, built with
/// SHIORI_SOCIAL). The plain Yorin target is checked by scripts/leak-guard.sh.
@MainActor
struct SocialFlavorTests {
    @Test func friendsBuildHasSocialFeatures() {
        #expect(Social.isEnabled)
        #expect(LibrarySection.allCases.first == .league)
        #expect(LibrarySection.offered("league") == .league)
        #expect(LibrarySection.offered("bogus") == nil)
    }

    @Test func socialLinksRoundTrip() throws {
        let link = try #require(AppLink(rawValue: "cards"))
        #expect(link == .social("cards"))
        #expect(link.rawValue == "cards")
        #expect(link.destination.tab == .library)
        #expect(link.destination.path == [.cardsHub])
        #expect(AppLink(rawValue: "nope") == nil)
    }

    @Test func captureSeriesBecomesACardContext() {
        let series = ShotSeries(
            sourceID: 7,
            mangaURL: "/manga/1",
            title: "Title",
            sourceName: "Source",
            chapterName: "Ch. 3",
            chapterNumber: 3,
            genre: "Action, Romance"
        )
        let context = CardSeriesContext(series)
        #expect(context.seriesTitle == "Title")
        #expect(context.chapterNumber == 3)
        #expect(context.genres == ReadUploadBuilder.genres("Action, Romance"))
        #expect(context.seriesKey == FriendsHash.seriesKey(sourceID: 7, mangaURL: "/manga/1"))
    }
}
