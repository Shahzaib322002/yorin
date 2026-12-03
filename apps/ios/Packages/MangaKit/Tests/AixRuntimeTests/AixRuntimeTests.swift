import Foundation
import MangaCore
import SourceRuntime
import Testing
import TestSupport
@testable import AixRuntime

/// Package handling with a synthetic package (`Fixtures/en.testsource-v3.aix`: a hand-made source.json and
/// filters.json, an empty WebAssembly module and a 1×1 icon).
///
/// Running a real Aidoku WebAssembly source end to end needs a compiled third-party package, which this repo no
/// longer ships; the WebAssembly host is covered by `PostcardTests`, `AixFormatTests` and the app's manual checks.
struct AixRuntimeTests {
    static func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
        return try Data(contentsOf: url)
    }

    static func manager() throws -> AixSourceManager {
        let defaults = try #require(UserDefaults(suiteName: "aix-tests-\(UUID().uuidString)"))
        return AixSourceManager(
            directory: FileManager.default.temporaryDirectory.appendingPathComponent("aix-\(UUID().uuidString)"),
            environment: SourceEnvironment(
                session: StubURLProtocol.session(),
                cookieStorage: StubURLProtocol.cookieStorage(),
                defaults: defaults,
                rateLimitsEnabled: false
            )
        )
    }

    @Test func refusesAMismatchedPackage() async throws {
        let manager = try Self.manager()
        let entry = AixSourceList.Entry(
            id: "en.other",
            name: "Other",
            version: 1,
            downloadURL: "x.aix",
            languages: ["en"]
        )
        await #expect(throws: AixPackage.Failure.self) {
            try await manager.install(package: Self.fixture("en.testsource-v3.aix"), entry: entry)
        }
    }
}
