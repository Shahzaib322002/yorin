import Foundation
import MangaCore
import SourceRuntime
import Testing
import TestSupport
@testable import ExtensionRuntime

/// Runs `tests.json` conformance cases against the real host, from fixtures only (never the network).
///
/// By default the bundled `Fixtures` (laid out like the extension repo: `src/<lang>/<name>/` and
/// `dist/<pkg>.js`) hold one synthetic, hand-written extension, `en.testsource`, against `manga.example.test`.
/// `$TACHIYOMI_EXTENSIONS_DIR` points the same harness at a built extension repo instead.
///
/// `tests.json`: `routes` map request URLs (exact, or `"match": "prefix"`) to fixture files;
/// each case calls one `Source` method (`popular`, `latest`, `search`, `mangaUpdate`, `details`,
/// `chapters`, `pages`, `imageURL`, `imageTransform`) and checks `expect`: dotted paths into the JSON result
/// (upstream field names, `length` for arrays) mapped to a value or to
/// `{"contains": …}`, `{"gt": …}` or `{"localDate": "yyyy-MM-dd"}`.
struct ExtensionConformanceTests {
    struct Case: Sendable, CustomTestStringConvertible {
        let pkg: String
        let directory: URL
        let name: String

        var testDescription: String {
            "\(pkg): \(name)"
        }
    }

    static let extensionsDirectory: URL? = {
        if let path = ProcessInfo.processInfo.environment["TACHIYOMI_EXTENSIONS_DIR"] {
            return URL(fileURLWithPath: path)
        }
        return Bundle.module.resourceURL?.appendingPathComponent("Fixtures", isDirectory: true)
    }()

    static let cases: [Case] = {
        guard let root = extensionsDirectory?.appendingPathComponent("src") else { return [] }
        var cases: [Case] = []
        let langs = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for lang in langs.sorted(by: { $0.path < $1.path }) {
            let names = (try? FileManager.default.contentsOfDirectory(at: lang, includingPropertiesForKeys: nil)) ?? []
            for directory in names.sorted(by: { $0.path < $1.path }) {
                guard let spec = try? TestSpec.load(from: directory) else { continue }
                let pkg = "\(lang.lastPathComponent).\(directory.lastPathComponent)"
                cases += spec.cases.map { Case(pkg: pkg, directory: directory, name: $0.name) }
            }
        }
        return cases
    }()

    @Test func bundledCasesWereFound() {
        #expect(Self.cases.count >= 9)
    }

    @Test(arguments: cases)
    func extensionCase(_ testCase: Case) async throws {
        let spec = try TestSpec.load(from: testCase.directory)
        let callSpec = try #require(
            spec.cases.first { $0.name == testCase.name }
        )
        let script = try loadScript(pkg: testCase.pkg)

        let hosts = try registerRoutes(spec.routes, directory: testCase.directory)
        let environment = SourceEnvironment(
            session: StubURLProtocol.session(),
            cookieStorage: StubURLProtocol.cookieStorage(),
            defaults: Self.temporaryDefaults(),
            rateLimitsEnabled: false
        )

        let context = try ExtensionContext(script: script, name: testCase.pkg, environment: environment)
        let sources = JSSource.sources(in: context, pkg: testCase.pkg)
        let source = try #require(sources.indices.contains(callSpec.source ?? 0) ? sources[callSpec.source ?? 0] : nil)

        let result: Any
        do {
            result = try await perform(callSpec, on: source)
        } catch {
            let requested = hosts.flatMap { StubURLProtocol.requests(to: $0).compactMap(\.url?.absoluteString) }
            Issue.record("\(callSpec.call) failed: \(error.localizedDescription)\nRequests made: \(requested)")
            return
        }
        for (path, expected) in callSpec.expect.sorted(by: { $0.key < $1.key }) {
            check(result, path: path, expected: expected)
        }
    }

    // MARK: Running a case

    private func perform(_ spec: TestSpec.Call, on source: JSSource) async throws -> Any {
        let args = spec.args ?? []
        func arg<T: Decodable>(_ index: Int, as _: T.Type) throws -> T {
            let data = try JSONSerialization.data(withJSONObject: args[index], options: .fragmentsAllowed)
            return try JSONDecoder().decode(T.self, from: data)
        }
        func json(_ value: some Encodable) throws -> Any {
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: .fragmentsAllowed)
        }
        func page(_ result: MangaPage) throws -> Any {
            try ["mangas": json(result.mangas.map(JSManga.init)), "hasNextPage": result.hasNextPage]
        }
        func manga(_ index: Int) throws -> SManga {
            try SManga(
                url: arg(index, as: [String: String].self)["url"] ?? "",
                title: arg(index, as: [String: String].self)["title"] ?? ""
            )
        }

        switch spec.call {
        case "popular":
            return try await page(source.popular(page: arg(0, as: Int.self)))
        case "latest":
            return try await page(source.latest(page: arg(0, as: Int.self)))
        case "search":
            return try await page(source.search(
                page: arg(0, as: Int.self),
                query: arg(1, as: String.self),
                filters: []
            ))
        case "details":
            return try await json(JSManga(source.details(manga(0))))
        case "chapters":
            return try await json(source.chapters(manga(0)).map(JSChapter.init))
        case "mangaUpdate":
            let update = try await source.mangaUpdate(manga(0), chapters: [], fetchDetails: true, fetchChapters: true)
            return try ["manga": json(JSManga(update.manga)), "chapters": json(update.chapters.map(JSChapter.init))]
        case "pages":
            let chapter = try SChapter(
                url: arg(0, as: [String: String].self)["url"] ?? "",
                name: arg(0, as: [String: String].self)["name"] ?? ""
            )
            return try await json(source.pages(chapter).map(JSPage.init))
        case "imageURL":
            let spec = try arg(0, as: [String: AnyCodableScalar].self)
            let page = Page(index: spec["index"]?.int ?? 0, url: spec["url"]?.string ?? "")
            return try await source.imageURL(page)
        case "imageTransform":
            return try await imageTransform(args, on: source)
        default:
            throw SourceError.unsupported("Unknown call \(spec.call) in tests.json")
        }
    }

    /// args: [page, width, height] → the tile moves the extension returns, or null.
    private func imageTransform(_ args: [Any], on source: JSSource) async throws -> Any {
        func arg<T: Decodable>(_ index: Int, as _: T.Type) throws -> T {
            let data = try JSONSerialization.data(withJSONObject: args[index], options: .fragmentsAllowed)
            return try JSONDecoder().decode(T.self, from: data)
        }
        let spec = try arg(0, as: [String: AnyCodableScalar].self)
        var page = Page(index: spec["index"]?.int ?? 0, url: spec["url"]?.string ?? "")
        page.imageURL = spec["imageUrl"]?.string
        let transform = try await source.context.invoke(
            "getImageTransform",
            source: source.index,
            arguments: [JSPage(page), arg(1, as: Int.self), arg(2, as: Int.self)],
            as: ImageTransform?.self
        )
        guard let transform else { return NSNull() }
        return try JSONSerialization.jsonObject(with: JSONEncoder().encode(transform))
    }

    private func check(_ result: Any, path: String, expected: Any, sourceLocation: SourceLocation = #_sourceLocation) {
        let actual = Self.resolve(result, path: path)
        let label = path.isEmpty ? "result" : path
        if let operation = expected as? [String: Any], operation.count == 1, let (name, operand) = operation.first {
            switch name {
            case "contains":
                #expect(
                    (actual as? String)?.contains(operand as? String ?? "") == true,
                    "\(label) = \(String(describing: actual)) should contain \(operand)",
                    sourceLocation: sourceLocation
                )
            case "gt":
                #expect(
                    ((actual as? NSNumber)?.doubleValue ?? -.infinity) > ((operand as? NSNumber)?.doubleValue ?? 0),
                    "\(label) = \(String(describing: actual)) should be > \(operand)",
                    sourceLocation: sourceLocation
                )
            case "localDate":
                let millis = (actual as? NSNumber)?.doubleValue ?? 0
                let formatter = DateFormatter()
                formatter.dateFormat = "yyyy-MM-dd"
                formatter.locale = Locale(identifier: "en_US_POSIX")
                let day = formatter.string(from: Date(timeIntervalSince1970: millis / 1000))
                #expect(
                    day == operand as? String,
                    "\(label) is \(day), expected \(operand)",
                    sourceLocation: sourceLocation
                )
            default:
                Issue.record("Unknown expectation \(name) for \(label)", sourceLocation: sourceLocation)
            }
            return
        }
        let matches = (actual as? NSObject).map { $0.isEqual(expected) } ?? false
        #expect(
            matches,
            "\(label) = \(String(describing: actual)), expected \(expected)",
            sourceLocation: sourceLocation
        )
    }

    static func resolve(_ value: Any, path: String) -> Any? {
        guard !path.isEmpty else { return value }
        var current: Any? = value
        for key in path.split(separator: ".").map(String.init) {
            switch current {
            case let array as [Any]:
                if key == "length" {
                    current = array.count
                } else if let index = Int(key), array.indices.contains(index) {
                    current = array[index]
                } else {
                    return nil
                }
            case let object as [String: Any]:
                current = object[key].flatMap { $0 is NSNull ? nil : $0 }
            default:
                return nil
            }
        }
        return current
    }

    // MARK: Setup

    private func loadScript(pkg: String) throws -> String {
        let file = try #require(Self.extensionsDirectory).appendingPathComponent("dist/\(pkg).js")
        guard let script = try? String(contentsOf: file, encoding: .utf8) else {
            Issue.record("\(file.path) is missing; run `npm run build` in the extension repo")
            throw SourceError.unsupported("missing build")
        }
        return script
    }

    /// Registers a stub for every host in `routes`. Unknown URLs get a 404 so the failure lists them.
    private func registerRoutes(_ routes: [TestSpec.Route], directory: URL) throws -> Set<String> {
        let loaded = try routes.map { route in
            try (route, Data(contentsOf: directory.appendingPathComponent(route.file)))
        }
        let hosts = Set(routes.compactMap { URL(string: $0.url)?.host })
        for host in hosts {
            StubURLProtocol.register(host: host) { request in
                let url = request.url?.absoluteString ?? ""
                let withoutFragment = url.split(separator: "#", maxSplits: 1).first.map(String.init) ?? url
                guard let (route, data) = loaded.first(where: { route, _ in
                    route.match == "prefix" ? withoutFragment.hasPrefix(route.url) : withoutFragment == route.url
                }) else {
                    return .init(status: 404, body: Data("No fixture for \(url)".utf8))
                }
                let type = route.file.hasSuffix(".json") ? "application/json" : "text/html; charset=utf-8"
                return .init(headers: ["Content-Type": type], body: data)
            }
        }
        return hosts
    }

    private static func temporaryDefaults() -> UserDefaults {
        let suite = "tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }
}

/// The parsed `tests.json`.
struct TestSpec {
    struct Route {
        let url: String
        let file: String
        let match: String?
    }

    struct Call {
        let name: String
        let source: Int?
        let call: String
        let args: [Any]?
        let expect: [String: Any]
    }

    let routes: [Route]
    let cases: [Call]

    static func load(from directory: URL) throws -> TestSpec {
        let data = try Data(contentsOf: directory.appendingPathComponent("tests.json"))
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SourceError.parsing("tests.json is not an object")
        }
        func calls(_ key: String) -> [Call]? {
            (root[key] as? [[String: Any]])?.map { item in
                Call(
                    name: item["name"] as? String ?? "unnamed",
                    source: item["source"] as? Int,
                    call: item["call"] as? String ?? "",
                    args: item["args"] as? [Any],
                    expect: item["expect"] as? [String: Any] ?? [:]
                )
            }
        }
        let routes = (root["routes"] as? [[String: Any]] ?? []).map { item in
            Route(
                url: item["url"] as? String ?? "",
                file: item["file"] as? String ?? "",
                match: item["match"] as? String
            )
        }
        return TestSpec(routes: routes, cases: calls("cases") ?? [])
    }
}

/// A JSON scalar, for reading loosely typed `args`.
enum AnyCodableScalar: Decodable {
    case int(Int)
    case string(String)
    case other

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else {
            self = .other
        }
    }

    var int: Int? {
        if case let .int(value) = self {
            return value
        }
        return nil
    }

    var string: String? {
        if case let .string(value) = self {
            return value
        }
        return nil
    }
}
