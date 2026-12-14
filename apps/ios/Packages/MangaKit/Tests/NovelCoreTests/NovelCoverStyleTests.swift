import NovelCore
import Testing

struct NovelCoverStyleTests {
    /// Values from desktop's `titleHue`.
    @Test func hueMatchesDesktop() {
        #expect(NovelCoverStyle.hue("Sousou no Frieren") == 149)
        #expect(NovelCoverStyle.hue("The Hobbit") == 252)
        #expect(NovelCoverStyle.hue("  ") == 61)
        #expect(NovelCoverStyle.hue(nil) == 61)
        #expect(NovelCoverStyle.hue("夜輪") == 267)
        #expect(NovelCoverStyle.hue("A Novel") == 222)
        #expect(NovelCoverStyle.hue(" a novel ") == 222)
    }

    @Test func longTitlesAreCut() {
        #expect(NovelCoverStyle.title("  A   Tale  ") == "A Tale")
        let long = String(repeating: "word ", count: 30)
        let cut = NovelCoverStyle.title(long)
        #expect(cut.count <= 70 && cut.hasSuffix("…"))
    }
}
