import Foundation
import Testing
@testable import Tachiyomi

@MainActor
struct WhatsNewTests {
    private let notes = ReleaseNotes(id: "r2", title: "R2", date: DateComponents(year: 2026, month: 11), highlights: [])

    private func make(lastSeen: String? = nil, testing: Bool = false) throws -> (WhatsNew, UserDefaults) {
        let defaults = try #require(UserDefaults(suiteName: "WhatsNewTests-\(UUID().uuidString)"))
        if let lastSeen {
            defaults.set(lastSeen, forKey: WhatsNew.lastSeenKey)
        }
        let launch = Onboarding.Launch(
            arguments: testing ? ["-uitest-reset"] : [],
            environment: [:]
        )
        return (WhatsNew(defaults: defaults, launch: launch, latest: notes), defaults)
    }

    @Test func decisionRules() {
        #expect(WhatsNew.decide(latestID: "r2", lastSeenID: "r1", onboardingShown: false, isTesting: false) == .show)
        #expect(WhatsNew.decide(latestID: "r2", lastSeenID: nil, onboardingShown: false, isTesting: false) == .show)
        #expect(WhatsNew.decide(latestID: "r2", lastSeenID: "r2", onboardingShown: false, isTesting: false) == .nothing)
        #expect(WhatsNew.decide(latestID: "r2", lastSeenID: nil, onboardingShown: true, isTesting: false) == .markSeen)
        #expect(WhatsNew.decide(latestID: "r2", lastSeenID: "r1", onboardingShown: false, isTesting: true) == .nothing)
    }

    @Test func showsOnceAfterAnUpdate() throws {
        let (whatsNew, defaults) = try make(lastSeen: "r1")
        whatsNew.onboardingChanged(to: .undecided)
        #expect(whatsNew.presented == nil)
        whatsNew.onboardingChanged(to: .hidden)
        #expect(whatsNew.presented?.id == "r2")
        #expect(defaults.string(forKey: WhatsNew.lastSeenKey) == "r2")
        whatsNew.presented = nil
        // Onboarding reopened from Settings and closed again: no second showing.
        whatsNew.onboardingChanged(to: .showing)
        whatsNew.onboardingChanged(to: .hidden)
        #expect(whatsNew.presented == nil)
        let (nextLaunch, _) = try make(lastSeen: defaults.string(forKey: WhatsNew.lastSeenKey))
        nextLaunch.onboardingChanged(to: .hidden)
        #expect(nextLaunch.presented == nil)
    }

    @Test func aFreshInstallSeesOnboardingInstead() throws {
        let (whatsNew, defaults) = try make()
        whatsNew.onboardingChanged(to: .undecided)
        whatsNew.onboardingChanged(to: .showing)
        whatsNew.onboardingChanged(to: .hidden)
        #expect(whatsNew.presented == nil)
        #expect(defaults.string(forKey: WhatsNew.lastSeenKey) == "r2")
    }

    @Test func neverShownUnderTests() throws {
        let (whatsNew, defaults) = try make(lastSeen: "r1", testing: true)
        whatsNew.onboardingChanged(to: .hidden)
        #expect(whatsNew.presented == nil)
        #expect(defaults.string(forKey: WhatsNew.lastSeenKey) == "r1")
        whatsNew.present()
        #expect(whatsNew.presented?.id == "r2")
    }

    @Test func releaseNotesAreWellFormed() {
        let ids = ReleaseNotes.all.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect((1 ... 8).contains(ReleaseNotes.latest.highlights.count))
        #expect(ReleaseNotes.latest.highlights.allSatisfy { !$0.title.isEmpty && !$0.detail.isEmpty })
    }

    /// Every release bumps `MARKETING_VERSION`, and every release needs its own entry on top: this fails when the
    /// version moved past the latest notes. Notes may be written ahead of the bump (latest newer than the version).
    @Test func theLatestNotesAreForThisVersion() throws {
        let version = try #require(Self.marketingVersion(), "MARKETING_VERSION not found")
        let latest = try #require(ReleaseNotes.latest.version, "The latest release notes have no version")
        #expect(
            Self.compare(latest, version) != .orderedAscending,
            "MARKETING_VERSION is \(version) but the latest What's new is for \(latest): add an entry on top of ReleaseNotes.all"
        )
        // Versions only grow down the list.
        let versions = ReleaseNotes.all.compactMap(\.version)
        #expect(zip(versions, versions.dropFirst()).allSatisfy { Self.compare($0, $1) == .orderedDescending })
    }

    /// project.yml next to this file's folder (the source of truth), else the host app's Info.plist.
    private static func marketingVersion(file: String = #filePath) -> String? {
        let project = URL(fileURLWithPath: file).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("project.yml")
        if let text = try? String(contentsOf: project, encoding: .utf8),
           let line = text.split(separator: "\n").first(where: { $0.contains("MARKETING_VERSION:") }) {
            let value = line.split(separator: ":", maxSplits: 1).last ?? ""
            let version = value.trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            if !version.isEmpty {
                return version
            }
        }
        return Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    private static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        lhs.compare(rhs, options: .numeric)
    }

    @Test func versionComparisonIsNumeric() {
        #expect(Self.compare("0.22.10", "0.22.9") == .orderedDescending)
        #expect(Self.compare("0.22.7", "0.22.7") == .orderedSame)
        #expect(Self.compare("0.22.6", "0.22.7") == .orderedAscending)
    }

    @Test func libraryLayoutsIsTheLatestThenTorrentsBetaFinalIDsAndAccounts() throws {
        // 0.22.11: category layouts, Show in library, clearer repository links; then 0.22.10's torrents, TorBox, your
        // own servers, plugins, live streams, search and subtitles; 0.22.9's Find repositories and beta, 0.22.8's
        // final IDs and the 0.22.7 accounts showcase.
        let layouts = ReleaseNotes.latest
        #expect(layouts.id == "2026-12-library-layouts")
        #expect(layouts.version == "0.22.11")
        #expect(layouts.highlights.map(\.title) == [
            "Category layouts", "Show in library", "Clearer repository links", "Import from trackers",
        ])
        let latest = try #require(ReleaseNotes.all.dropFirst().first)
        #expect(latest.id == "2026-12-torrents")
        #expect(latest.version == "0.22.10")
        #expect(latest.showcase == nil)
        let newest = latest.highlights.map(\.title)
        #expect(newest.contains("Play torrent streams"))
        #expect(latest.highlights.first?.detail.contains("add-on's next torrent") == true)
        #expect(newest.contains("TorBox"))
        #expect(newest.contains("Real-Debrid"))
        #expect(newest.contains("New-episode notifications"))
        #expect(newest.contains("Home Screen widgets"))
        #expect(newest.contains("Local video files"))
        #expect(newest.contains("Your own servers and folders"))
        #expect(newest.contains("Plugins"))
        #expect(newest.contains("Clearer Sources and categories"))
        #expect(newest.contains("Streams as they arrive"))
        #expect(newest.contains("Search and subtitles"))
        #expect(newest.count == 12)
        let beta = try #require(ReleaseNotes.all.dropFirst(2).first)
        #expect(beta.id == "2026-12-beta")
        #expect(beta.version == "0.22.9")
        #expect(beta.highlights.map(\.title).contains("Find repositories"))
        let finalIDs = try #require(ReleaseNotes.all.dropFirst(3).first)
        #expect(finalIDs.id == "2026-12-final-ids")
        #expect(finalIDs.version == "0.22.8")
        #expect(finalIDs.highlights.map(\.title).contains("Add your sources"))
        let accounts = try #require(ReleaseNotes.all.dropFirst(4).first)
        #expect(accounts.id == "2026-12-accounts")
        #expect(accounts.showcase == .accounts)
        #expect(AccountShowcaseView.Page.allCases.count == 5)
        #expect(AccountShowcaseView.Page.allCases.last == .list)
        let titles = accounts.highlights.map(\.title)
        #expect(titles.contains("Send to TV"))
        #expect(titles.contains("Watching from"))
        let ids = ReleaseNotes.all.map(\.id)
        let expected = [
            "2026-12-library-layouts",
            "2026-12-torrents",
            "2026-12-beta",
            "2026-12-final-ids",
            "2026-12-accounts",
            "2026-12-browse-modern",
            "2026-12-sub-dub",
            "2026-12-mpv",
            "2026-11-offline",
            "2026-11-movies-tv",
            "2026-11-discover",
            "2026-11-yorin",
        ]
        #expect(Array(ids.prefix(expected.count)) == expected)
        let brand = try? #require(ReleaseNotes.all.first { $0.id == "2026-11-yorin" })
        #expect(brand?.title == "Shiori is now Yorin")
        #expect(brand?.showcase == .brand)
        #expect(BrandShowcaseView.Page.allCases.count == 2)
        #expect(ReleaseNotes.all.filter { $0.showcase == .media }.map(\.id) == ["2026-11-media"])
        #expect(Brand.tagline == "Your nights, in one ring.")
        #expect(Brand.pronunciation == "夜輪 · YOH-rin")
    }

    @Test func switchesShowOnlyWithTheReleaseThatIntroducesThem() {
        // The media switch belongs to the release that introduced it (the media showcase).
        #expect(ReleaseNotes.all.first { $0.switches.contains(.media) }?.id == "2026-11-media")
        let offered = ReleaseNotes.all.flatMap(\.switches)
        #expect(Set(offered).count == offered.count)
    }
}
