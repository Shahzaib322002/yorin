import Foundation
import Testing
@testable import Tachiyomi

/// The repository label shown next to sources in migration.
struct SourceOriginTests {
    @Test func namesTheRepositoryTheSourceCameFrom() throws {
        let raw = try #require(URL(string:
            "https://raw.githubusercontent.com/example/extensions/repo/index.json"))
        #expect(AppModel.repositoryLabel(raw) == "extensions")
        let pages = try #require(URL(string: "https://example.github.io/sources/index.min.json"))
        #expect(AppModel.repositoryLabel(pages) == "example")
        let other = try #require(URL(string: "https://www.example.org/list.json"))
        #expect(AppModel.repositoryLabel(other) == "example.org")
    }
}
