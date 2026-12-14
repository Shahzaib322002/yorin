import Foundation
import Testing
@testable import MangaCore

struct RepositorySiblingsTests {
    private func url(_ text: String) -> URL {
        URL(string: text)!
    }

    @Test func aFileLinkOffersTheOtherIndexFilesInItsFolder() {
        let siblings = RepositorySiblings.siblings(of: url("https://example.org/extensions/index.json"))
        #expect(siblings.map(\.kind) == [.aidokuList, .mediaRepo, .novelRepo])
        #expect(siblings[0].urls == [url("https://example.org/extensions/index.min.json")])
        #expect(siblings[2].urls.map(\.lastPathComponent) == ["plugins.json", "plugins.min.json"])
    }

    @Test func theLinksOwnKindIsLeftOutWhicheverNameItUses() {
        let min = RepositorySiblings.siblings(of: url("https://example.org/p/plugins.min.json"))
        #expect(min.map(\.kind) == [.mangaRepo, .aidokuList, .mediaRepo])
        let media = RepositorySiblings.siblings(of: url("https://example.org/media.JSON"))
        #expect(media.map(\.kind) == [.mangaRepo, .aidokuList, .novelRepo])
    }

    @Test func otherFilesHaveNoSiblings() {
        #expect(RepositorySiblings.siblings(of: url("https://example.org/manifest.json")).isEmpty)
        #expect(RepositorySiblings.siblings(of: url("https://example.org/")).isEmpty)
    }

    @Test func rawGitHubLinksKeepTheirBranchFolder() {
        let siblings = RepositorySiblings.siblings(
            of: url("https://raw.githubusercontent.com/example/repo/main/sub/index.min.json")
        )
        #expect(siblings.first?.urls == [url("https://raw.githubusercontent.com/example/repo/main/sub/index.json")])
    }

    @Test func aGitHubPageTriesTheDefaultBranchThenRepo() {
        let all = RepositorySiblings.candidates(forGitHubPage: url("https://github.com/example/extensions"))
        #expect(all.map(\.kind) == [.mangaRepo, .aidokuList, .mediaRepo, .novelRepo])
        #expect(all[0].urls == [
            url("https://raw.githubusercontent.com/example/extensions/HEAD/index.json"),
            url("https://raw.githubusercontent.com/example/extensions/repo/index.json"),
        ])
        #expect(all[3].urls.count == 4)
    }

    @Test func aGitHubTreeLinkUsesItsBranchAndFolder() {
        let all = RepositorySiblings.candidates(
            forGitHubPage: url("https://github.com/example/extensions.git/tree/dev/lists/")
        )
        #expect(all[1].urls == [url("https://raw.githubusercontent.com/example/extensions/dev/lists/index.min.json")])
        #expect(RepositorySiblings.githubRepo(url("https://github.com/example/extensions/tree/dev/lists"))?
            .path == "lists")
    }

    @Test func notARepositoryPageIsNotOne() {
        #expect(RepositorySiblings.candidates(forGitHubPage: url("https://example.org/example/extensions")).isEmpty)
        #expect(RepositorySiblings.candidates(forGitHubPage: url("https://github.com/example")).isEmpty)
        #expect(RepositorySiblings.candidates(forGitHubPage: url("https://github.com/settings/profile")).isEmpty)
        #expect(RepositorySiblings.candidates(forGitHubPage: url("https://github.com/example/r/issues/4")).isEmpty)
    }

    @Test func aBlobLinkBecomesItsRawFile() {
        #expect(RepositorySiblings.rawURL(forGitHubBlob: url("https://github.com/example/r/blob/main/a/index.json"))
            == url("https://raw.githubusercontent.com/example/r/main/a/index.json"))
        #expect(RepositorySiblings.rawURL(forGitHubBlob: url("https://github.com/example/r")) == nil)
    }
}
