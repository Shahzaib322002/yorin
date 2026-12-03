import Testing
@testable import MangaCore

/// Parity with Kotlin's `HttpSource.generateId`.
///
/// Every expected value below is an ID hard-coded in a `build.gradle.kts` of
/// keiyoushi/extensions-source at d9420cd1, so it was produced by the Kotlin implementation,
/// not by this one. Each was confirmed to equal `generateId(name, lang, versionId)` for the
/// name, language and version shown. Together they cover mixed case, spaces, punctuation,
/// non-ASCII names, regional language codes and version IDs above 1.
struct SourceIDTests {
    struct Fixture: Sendable, CustomTestStringConvertible {
        let name: String
        let lang: String
        let versionId: Int
        let id: Int64
        /// Upstream directory whose `build.gradle.kts` hard-codes the ID.
        let upstream: String

        init(_ name: String, _ lang: String, _ versionId: Int, _ id: Int64, _ upstream: String) {
            self.name = name
            self.lang = lang
            self.versionId = versionId
            self.id = id
            self.upstream = upstream
        }

        var testDescription: String {
            "\(name) (\(lang)) v\(versionId)"
        }
    }

    /// name, lang, versionId, expected ID, upstream path
    static let fixtures: [Fixture] = [
        .init("YuriNeko", "vi", 1, 4_413_681_066_613_655_890, "src/vi/yurineko"),
        .init("Corona EX", "ja", 1, 4_760_608_706_245_794_364, "src/ja/coronaex"),
        .init("HenChan", "ru", 1, 5_504_588_601_186_153_612, "src/ru/henchan"),
        .init("YaoiChan", "ru", 1, 2_466_512_768_990_363_955, "src/ru/yaoichan"),
        .init("Com-X", "ru", 1, 1_114_173_092_141_608_635, "src/ru/comx"),
        .init("Desu", "ru", 1, 6_684_416_167_758_830_305, "src/ru/desu"),
        .init("SelfManga", "ru", 1, 5_227_602_742_162_454_547, "src/ru/selfmanga"),
        .init("小黄书", "zh-Hans", 1, 170_542_391_855_030_753, "src/all/yellownote"),
        .init("Mundo Hentai", "pt-BR", 2, 141_171_756_957_474_060, "src/pt/mundohentai"),
        .init("Hipercool", "pt-BR", 2, 2_379_514_871_370_953_957, "src/pt/hipercool"),
        .init("Doujindesu", "id", 1, 7_704_282_043_609_669_342, "src/id/doujindesu"),
        .init("Shadow Manga", "es", 1, 5_649_269_152_264_667_286, "src/es/shadowmanga"),
        .init("Assorted Scans", "en", 3, 8_088_090_686_762_347_480, "src/en/assortedscans"),
        .init("Flame Comics", "en", 2, 8_531_542_650_987_673_943, "src/en/flamecomics"),
        .init("Arc-Relight", "en", 3, 6_809_555_026_902_049_727, "src/en/arcrelight"),
    ]

    @Test(arguments: fixtures)
    func matchesKotlinGenerateId(_ fixture: Fixture) {
        #expect(SourceID.generate(name: fixture.name, lang: fixture.lang, versionId: fixture.versionId) == fixture.id)
    }

    @Test func versionIdDefaultsToOne() {
        #expect(SourceID.generate(name: "Desu", lang: "ru") == 6_684_416_167_758_830_305)
    }

    @Test func nameIsCaseInsensitiveButLangIsNot() {
        #expect(SourceID.generate(name: "DESU", lang: "ru") == SourceID.generate(name: "desu", lang: "ru"))
        #expect(SourceID.generate(name: "Desu", lang: "RU") != SourceID.generate(name: "Desu", lang: "ru"))
    }

    /// The MD5 of `"desu/ru/1"` and `"flame comics/en/2"` starts with a byte ≥ 0x80, so these
    /// two only match upstream if the sign bit is cleared rather than the value wrapping negative.
    @Test func clearsTheSignBitWhenTheDigestHasItSet() {
        let desu = SourceID.generate(name: "Desu", lang: "ru")
        let flame = SourceID.generate(name: "Flame Comics", lang: "en", versionId: 2)
        #expect(desu == 6_684_416_167_758_830_305)
        #expect(flame == 8_531_542_650_987_673_943)
    }
}
