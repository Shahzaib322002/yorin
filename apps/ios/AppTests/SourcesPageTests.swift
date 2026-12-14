import Foundation
import MangaCore
import Testing
@testable import Tachiyomi

/// The Sources page's pure rules: health in words, the pick-list ticks and the install queue's bookkeeping.
struct SourcesPageTests {
    @Test func healthyIsWorking() {
        let line = SourceHealthWords.line(.init(status: .healthy))
        #expect(line.text == "Working")
        #expect(line.tone == .ok)
        #expect(line.action == nil)
    }

    @Test func unknownSaysNothing() {
        #expect(SourceHealthWords.line(.init(status: .unknown)) == .none)
    }

    @Test func updateReadyBeatsWorking() {
        let line = SourceHealthWords.line(.init(status: .healthy, hasUpdate: true))
        #expect(line.text == "Update ready")
        #expect(line.action == .update)
    }

    @Test func cloudflareOffersTheSite() {
        let line = SourceHealthWords.line(.init(status: .needsCloudflare))
        #expect(line.text.hasPrefix("Not loading"))
        #expect(line.tone == .bad)
        #expect(line.action == .openSite)
    }

    @Test func failingGivesTheReasonAndRetry() {
        let line = SourceHealthWords.line(.init(status: .failing, reason: "HTTP 503 · Browsing"))
        #expect(line.text == "Not loading · HTTP 503 · Browsing")
        #expect(line.action == .retry)
    }

    @Test func aFailureBeatsAnUpdate() {
        let line = SourceHealthWords.line(.init(status: .failing, hasUpdate: true))
        #expect(line.tone == .bad)
    }

    @Test func slowAndUnverifiedAreWarnings() {
        #expect(SourceHealthWords.line(.init(status: .degraded)).text == "Slow lately")
        #expect(SourceHealthWords.line(.init(status: .healthy, unverified: true)).text == "Unverified repo")
    }

    @Test func serversAndAddOns() {
        #expect(SourceHealthWords.line(.init(unreachable: true)) == .init(
            text: "Can't reach it",
            tone: .bad,
            action: .retry
        ))
        let link = SourceHealthWords.line(.init(needsLink: true))
        #expect(link.text.hasPrefix("Needs its private link"))
        #expect(link.action == .addLink)
        #expect(SourceHealthWords.line(.init(brokenReason: "Bad script")).text == "Not loading · Bad script")
    }

    @Test func summaryLine() {
        #expect(SourceHealthWords.summary(installed: 0, problems: 0) == "Nothing installed yet")
        #expect(SourceHealthWords.summary(installed: 23, problems: 1) == "23 installed · all working but 1")
        #expect(SourceHealthWords.summary(installed: 23, problems: 0) == "23 installed")
        #expect(SourceHealthWords.summary(installed: 9, problems: 3) == "9 installed · 3 need a look")
    }

    @Test func repoAddressesCompareWithoutTheUsualNoise() {
        #expect(SourcesPageModel.key("HTTP://Example.org/a/") == SourcesPageModel.key("https://example.org/a"))
    }

    @Test func tabsKeepTheOldRoutes() {
        #expect(ExtensionsTab(mode: .novels) == .novels)
        #expect(ExtensionsTab.allCases.map(\.title) == ["All", "Manga", "Anime", "Movies & TV", "Books", "Book servers"])
    }
}
