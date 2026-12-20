import Foundation
import Testing
@testable import SourceRuntime

struct CloudStreamRepoLogicTests {
    private typealias Logic = CloudStreamRepoLogic

    private func ext(_ name: String, _ version: String?, installed: String? = nil) -> YorinServerExtension {
        YorinServerExtension(internalName: name, name: name, version: version, installedVersion: installed, error: nil)
    }

    @Test func `repo links compare without scheme, case or slash`() {
        #expect(Logic.key("HTTPS://Example.com/repo.json/") == Logic.key("example.com/repo.json"))
        #expect(Logic.key("cloudstreamrepo://example.com/r") == Logic.key("https://example.com/r"))
    }

    @Test func `a repo routes to the server that lists it, this iPhone first`() {
        let remote = Logic.Host(serverID: 1, isOnThisIPhone: false, isConnected: true, repoURLs: ["https://a/r"])
        let phone = Logic.Host(serverID: 2, isOnThisIPhone: true, isConnected: true, repoURLs: ["https://a/r/"])
        let other = Logic.Host(serverID: 3, isOnThisIPhone: false, isConnected: true, repoURLs: ["https://b/r"])
        #expect(Logic.server(hosting: "https://a/r", in: [remote, phone, other]) == 2)
        #expect(Logic.server(hosting: "https://b/r", in: [remote, phone, other]) == 3)
        #expect(Logic.server(hosting: "https://c/r", in: [remote, phone, other]) == nil)
    }

    @Test func `a connected server wins over a paused one`() {
        let paused = Logic.Host(serverID: 1, isOnThisIPhone: true, isConnected: false, repoURLs: ["https://a/r"])
        let live = Logic.Host(serverID: 2, isOnThisIPhone: false, isConnected: true, repoURLs: ["https://a/r"])
        #expect(Logic.server(hosting: "https://a/r", in: [paused, live]) == 2)
    }

    @Test func `row actions follow install and update state`() {
        #expect(Logic.actions(for: ext("a", "3")) == [.install])
        #expect(Logic.actions(for: ext("a", "3", installed: "3")) == [.remove])
        #expect(Logic.actions(for: ext("a", "10", installed: "9")) == [.update, .remove])
        #expect(Logic.actions(for: ext("a", "2", installed: "9")) == [.remove])
    }

    @Test func `versions line and progress words`() {
        #expect(Logic.versionLine(ext("a", "5", installed: "4")) == "Update to v5 · installed v4")
        #expect(Logic.versionLine(ext("a", "5")) == "v5")
        #expect(Logic.Progress.working(.install).workingText == "Installing…")
        #expect(Logic.Progress.idle.workingText == nil)
    }

    @Test func `updates first then installed then the rest`() {
        let list = [ext("c", "1"), ext("b", "1", installed: "1"), ext("a", "2", installed: "1")]
        #expect(Logic.ordered(list).map(\.name) == ["a", "b", "c"])
    }

    @Test func `paused engine words`() {
        #expect(Logic.stateLine(isOnThisIPhone: true, isConnected: false, isChecking: true)
            == "Starting extensions on this iPhone…")
        #expect(Logic.stateLine(isOnThisIPhone: true, isConnected: true, isChecking: false) == nil)
    }

    @Test func `grouping keeps order, puts the lead first and leaves plain items out`() {
        let items = [("a", "R1"), ("b", "R2"), ("c", "R1"), ("lead", "R1"), ("z", "")]
        let result = Logic.grouped(items, group: { $0.1.isEmpty ? nil : $0.1 }, isLead: { $0.0 == "lead" })
        #expect(result.plain.map(\.0) == ["z"])
        #expect(result.groups.map(\.name) == ["R1", "R2"])
        #expect(result.groups[0].items.map(\.0) == ["lead", "a", "c"])
    }

    @Test func `the repository cache survives a save and a load`() throws {
        let repo = YorinServerRepo(url: "https://a/r", name: "R", extensions: [
            YorinServerExtension(
                internalName: "x", name: "X", version: "2", installedVersion: "1", error: nil,
                iconURL: "https://i", language: "en", types: ["Anime"]
            ),
        ])
        let data = try #require(Logic.encodeCache([7: [repo]]))
        #expect(Logic.decodeCache(data) == [7: [repo]])
        #expect(Logic.decodeCache(Data("nope".utf8)).isEmpty)
    }
}
