import Foundation
import Testing
@testable import MangaCore

/// The `discordPresence` group of `contracts/fixtures/logic-cases.json`.
struct DiscordPresenceFixtureTests {
    struct Expect: Decodable {
        var type: String
        var details: String
        var state: String?
        var startMs: Int64?
        var endMs: Int64?
        var largeImage: String
        var largeText: String?
        var smallImage: String
        var smallText: String?
        var buttons: [DiscordPresence.Button]?
    }

    struct Case: Decodable {
        var name: String
        var event: DiscordPresence.Event
        var settings: DiscordPresence.Settings
        var now: Int64
        var expect: Expect?
    }

    struct Group: Decodable { var activity: [Case] }
    struct File: Decodable { var discordPresence: Group }

    static func cases() throws -> [Case] {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 7 {
            url.deleteLastPathComponent()
        }
        let data = try Data(contentsOf: url.appendingPathComponent("contracts/fixtures/logic-cases.json"))
        return try JSONDecoder().decode(File.self, from: data).discordPresence.activity
    }

    @Test func everyFixtureCase() throws {
        let cases = try Self.cases()
        #expect(!cases.isEmpty)
        for item in cases {
            let got = DiscordPresence.activity(item.event, item.settings, now: item.now)
            guard let want = item.expect else {
                #expect(got == nil, "\(item.name): expected nothing")
                continue
            }
            guard let got else {
                Issue.record("\(item.name): expected an activity")
                continue
            }
            #expect(got.type.rawValue == want.type, "\(item.name): type")
            #expect(got.details == want.details, "\(item.name): details")
            #expect(got.state == want.state, "\(item.name): state")
            #expect(got.startMs == want.startMs, "\(item.name): startMs")
            #expect(got.endMs == want.endMs, "\(item.name): endMs")
            #expect(got.largeImage == want.largeImage, "\(item.name): largeImage")
            #expect(got.smallImage == want.smallImage, "\(item.name): smallImage")
            if let text = want.largeText {
                #expect(got.largeText == text, "\(item.name): largeText")
            }
            if let text = want.smallText {
                #expect(got.smallText == text, "\(item.name): smallText")
            }
            #expect(got.buttons == (want.buttons ?? []), "\(item.name): buttons")
        }
    }

    @Test func coversArePublicHttpsHostsOnly() {
        #expect(DiscordPresence.publicCover("https://s4.anilist.co/file/x.jpg"))
        #expect(DiscordPresence.publicCover("https://image.tmdb.org/t/p/w500/a.jpg"))
        #expect(!DiscordPresence.publicCover("http://s4.anilist.co/x.jpg"))
        #expect(!DiscordPresence.publicCover("https://s4.anilist.co@evil.example/x.jpg"))
        #expect(!DiscordPresence.publicCover("https://my-addon.example/poster.jpg"))
        #expect(!DiscordPresence.publicCover("https://s4.anilist.co.evil.example/x.jpg"))
    }

    @Test func longTitleKeepsTheBrandInTheTooltip() {
        var event = DiscordPresence.Event(kind: .manga, title: String(repeating: "A", count: 300))
        event.anilistId = 132_029
        var settings = DiscordPresence.Settings()
        settings.enabled = true
        let got = DiscordPresence.activity(event, settings, now: 0)
        #expect(got?.largeText.unicodeScalars.count == DiscordPresence.maxText)
        #expect(got?.largeText.hasSuffix("… · Yorin") == true)
        #expect(got?.buttons.map(\.label) == ["Get Yorin", "View on AniList"])
    }
}
