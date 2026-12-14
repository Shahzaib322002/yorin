import MangaData
import NovelCore
import Testing

struct NovelBookSourceIDTests {
    /// MangaData cannot import NovelCore, so it computes the two fixed ids itself; they must match.
    @Test func mangaDataKnowsTheFixedBookSources() {
        #expect(NovelBookSources.localSourceID == NovelIDs.localSourceID)
        #expect(NovelBookSources.gutenbergSourceID == NovelIDs.gutenbergSourceID)
        #expect(NovelBookSources.contains(NovelIDs.gutenbergSourceID))
        #expect(!NovelBookSources.contains(NovelIDs.lnreaderSourceID(pluginID: "example")))
    }
}
