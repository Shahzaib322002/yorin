import Foundation
import SourceRuntime
import Testing
@testable import MediaRuntime

private struct FakeHost: LocalExtensionHost {
    func call(_ method: String, json _: Data) async throws -> Data {
        let body: String = switch method {
        case "anime.popular", "anime.search":
            #"{"animes":[{"url":"/a/1","title":"One","thumbnailUrl":"https://x/c.png"}],"hasNextPage":false}"#
        case "anime.details":
            #"{"url":"/a/1","title":"One","genre":"Action, Drama","status":2,"description":"d"}"#
        case "anime.episodes":
            #"[{"url":"/e/2","name":"Two","episodeNumber":2},{"url":"/e/1","name":"One","episodeNumber":-1}]"#
        case "anime.videos":
            #"[{"url":"https://v/1.m3u8","quality":"720p","headers":{"Referer":"https://x"}}]"#
        default: "[]"
        }
        return Data(body.utf8)
    }
}

@Suite struct LocalAnimeBackendTests {
    private func host() -> MediaSourceHost {
        let info = LocalSourceInfo(id: "5", name: "Ex", lang: "en", supportsLatest: false, pkgName: "p", baseUrl: nil)
        return MediaSourceHost(
            native: LocalAnimeBackend(info: info, host: FakeHost()),
            scriptID: "5",
            description: LocalAnimeBackend.description(of: info, version: "1")
        )
    }

    @Test func homeSearchDetailAndStreams() async throws {
        let host = host()
        let home = try await host.getHome()
        #expect(home.count == 1)
        #expect(home[0].items[0].cover == "https://x/c.png")
        #expect(try await host.search(query: "o").first?.url == "/a/1")
        let detail = try await host.getDetail(url: "/a/1")
        #expect(detail.item.genres == ["Action", "Drama"])
        #expect(detail.status == "Completed")
        #expect(detail.episodes.map(\.number) == [2, 1])
        let streams = try await host.getVideoSources(episodeUrl: "/e/1")
        #expect(streams.first?.headers["Referer"] == "https://x")
        #expect(streams.first?.quality == "720p")
    }
}
