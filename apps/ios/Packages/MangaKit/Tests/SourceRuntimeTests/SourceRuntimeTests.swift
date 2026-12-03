import Testing
@testable import SourceRuntime

/// Proves SwiftSoup is linked and parsing works, which is what every HTML source needs.
@Test func parsesHTMLWithSwiftSoup() throws {
    let document = try SourceRuntime.parse(html: "<ul><li class='title'>Chapter 1</li></ul>")
    #expect(try document.select("li.title").text() == "Chapter 1")
}
