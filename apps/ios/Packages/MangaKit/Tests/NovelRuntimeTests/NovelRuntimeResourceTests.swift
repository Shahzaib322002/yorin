import Foundation
import Testing
@testable import NovelRuntime

/// The bundled scripts are copies of `shared/novel-runtime/dist`; drift fails here.
struct NovelRuntimeResourceTests {
    private static var dist: URL {
        NovelFixtures.root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/novel-runtime/dist")
    }

    private func pins() throws -> [String: String] {
        let text = try String(contentsOf: Self.dist.appendingPathComponent("SHA256SUMS"), encoding: .utf8)
        var pins: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(whereSeparator: \.isWhitespace)
            if parts.count == 2 {
                pins[String(parts[1])] = String(parts[0])
            }
        }
        return pins
    }

    @Test(arguments: NovelScripts.fileNames)
    func bundledScriptMatchesThePin(_ name: String) throws {
        let pin = try #require(pins()[name])
        #expect(NovelScripts.sha256(of: name) == pin)
        // The bundle is byte for byte the shared file.
        let shared = try Data(contentsOf: Self.dist.appendingPathComponent(name))
        #expect(Data(NovelScripts.source(name).utf8) == shared)
    }

    @Test func sharedDistMatchesItsSums() throws {
        for (name, pin) in try pins() {
            let data = try Data(contentsOf: Self.dist.appendingPathComponent(name))
            #expect(NovelScripts.sha256Hex(data) == pin, "\(name)")
        }
    }
}
