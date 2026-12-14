import Foundation
import Testing
@testable import NovelRuntime

struct NovelFiltersTests {
    private func filters() throws -> NovelJSON {
        let json = """
        {"genre":{"label":"Genre","type":"Picker","value":"all",
          "options":[{"label":"All","value":"all"},{"label":"Fantasy","value":"fantasy"}]},
         "done":{"label":"Completed only","type":"Switch","value":false},
         "tags":{"label":"Tags","type":"XCheckbox","value":{"include":[],"exclude":[]},
          "options":[{"label":"Magic","value":"magic"}]},
         "author":{"label":"Author","type":"Text","value":""},
         "odd":{"label":"Odd","type":"MultiText","value":[]}}
        """
        return try JSONDecoder().decode(NovelJSON.self, from: Data(json.utf8))
    }

    @Test func readsDefinitionsAndSkipsUnknownTypes() throws {
        let definitions = try NovelFilters.definitions(from: filters())
        #expect(definitions.map(\.key) == ["author", "done", "genre", "tags"])
        let genre = try #require(definitions.first { $0.key == "genre" })
        #expect(genre.kind == .picker && genre.options.map(\.value) == ["all", "fantasy"])
        #expect(genre.defaultValue == .string("all"))
    }

    @Test func sendsOnlyChangedValues() throws {
        let definitions = try NovelFilters.definitions(from: filters())
        #expect(NovelFilters.changed([:], definitions: definitions).isEmpty)
        let changed = NovelFilters.changed(
            ["genre": .string("fantasy"), "done": .bool(false), "author": .string("")],
            definitions: definitions
        )
        #expect(changed.keys.sorted() == ["genre"])
        #expect(changed["genre"]?.type == "Picker")
    }
}
