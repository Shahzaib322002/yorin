import Foundation
@testable import MangaData
import Testing

private struct FixtureCase: Decodable {
    var name: String
    var prev: [String: NovelSettingValue]?
    var inputObject: [String: NovelSettingValue]?
    var expected: [String: NovelSettingValue]

    enum CodingKeys: String, CodingKey { case name, prev, input, expected }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        prev = try container.decodeIfPresent([String: NovelSettingValue].self, forKey: .prev)
        inputObject = try? container.decode([String: NovelSettingValue].self, forKey: .input)
        expected = try container.decode([String: NovelSettingValue].self, forKey: .expected)
    }
}

private struct FixtureContrastCase: Decodable {
    var fg: String
    var bg: String
    var ratio: Double
    var adjusted: String
}

private struct FixtureProfileExpected: Decodable {
    var name: String
    var settings: [String: NovelSettingValue]
}

private struct FixtureProfileCase: Decodable {
    var name: String
    var input: String
    var expected: [FixtureProfileExpected]
}

private struct FixtureCases<Item: Decodable>: Decodable {
    var cases: [Item]
}

private struct Fixture: Decodable {
    var defaults: [String: NovelSettingValue]
    var cases: [FixtureCase]
    var contrast: FixtureCases<FixtureContrastCase>
    var profiles: FixtureCases<FixtureProfileCase>
}

/// `contracts/fixtures/novels/reader/settings-cases.json`: the golden cases the shared reader's `normalizeSettings`
/// passes too.
struct NovelReaderSettingsTests {
    private static func load() throws -> Fixture {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 7 {
            url.deleteLastPathComponent()
        }
        let file = url.appendingPathComponent("contracts/fixtures/novels/reader/settings-cases.json")
        let data = try Data(contentsOf: file)
        return try JSONDecoder().decode(Fixture.self, from: data)
    }

    @Test func defaultsMatchTheContract() throws {
        let fixture = try Self.load()
        #expect(NovelReaderSettings().dictionary == fixture.defaults)
    }

    @Test func normalisingMatchesEveryCase() throws {
        let fixture = try Self.load()
        for item in fixture.cases {
            var settings = NovelReaderSettings()
            if let prev = item.prev { settings.apply(prev) }
            settings.apply(item.inputObject ?? [:])
            let expected = fixture.defaults.merging(item.expected) { _, new in new }
            #expect(settings.dictionary == expected, "\(item.name)")
        }
    }

    @Test func contrastIsKeptAtFourAndAHalf() throws {
        for item in try Self.load().contrast.cases {
            let ratio = NovelReaderSettings.contrastRatio(item.fg, item.bg)
            #expect((ratio * 100).rounded() / 100 == item.ratio, "\(item.fg) on \(item.bg)")
            #expect(NovelReaderSettings.ensureContrast(item.fg, against: item.bg) == item.adjusted, "\(item.fg)")
        }
    }

    @Test func profilesMatchEveryCase() throws {
        for item in try Self.load().profiles.cases {
            let parsed = NovelReaderProfile.parse(json: item.input)
            #expect(parsed.map(\.name) == item.expected.map(\.name), "\(item.name)")
            for (profile, expected) in zip(parsed, item.expected) {
                let want = NovelReaderSettings().dictionary.merging(expected.settings) { _, new in new }
                #expect(profile.settings.dictionary == want, "\(item.name)")
            }
        }
    }

    @Test func profilesRoundTripAsJSON() {
        let list = [
            NovelReaderProfile(name: "Day", settings: NovelReaderSettings()),
            NovelReaderProfile(name: "Dim", settings: NovelReaderSettings().applying(["dim": .number(30)])),
        ]
        #expect(NovelReaderProfile.parse(json: NovelReaderProfile.json(list)) == list)
    }
}
