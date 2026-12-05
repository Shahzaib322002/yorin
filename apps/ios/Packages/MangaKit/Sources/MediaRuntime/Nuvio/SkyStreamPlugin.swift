import Foundation
import MediaCore
import SourceRuntime

/// Running SkyStream-format plugins as Nuvio providers (`docs/CLOUDSTREAM_SKYSTREAM.md`, "Running"): `plugin.js` out
/// of its `.sky` file, and the provider code that runs it behind the adapter (`skystream.js`, the desktop's
/// `yorin-nuvio/src/skystream.js` byte for byte).
public enum SkyStreamPlugin {
    /// The adapter every SkyStream provider runs behind.
    public static let adapter: String = {
        guard let adapterURL, let text = try? String(contentsOf: adapterURL, encoding: .utf8) else { return "" }
        return text
    }()

    /// The bundled `skystream.js`.
    static var adapterURL: URL? {
        Bundle.module.url(forResource: "skystream", withExtension: "js")
    }

    public struct Failure: Error, LocalizedError, Hashable {
        public let message: String

        public init(message: String) {
            self.message = message
        }

        public var errorDescription: String? {
            message
        }
    }

    /// `plugin.js` from a `.sky` file (a ZIP), as UTF-8 text (at most 4 MB).
    public static func pluginJS(_ sky: Data) throws -> String {
        let archive: ZipArchive
        do {
            archive = try ZipArchive(data: sky)
        } catch {
            throw Failure(message: "The .sky file is not a ZIP archive")
        }
        guard archive.entries["plugin.js"] != nil else { throw Failure(message: "The .sky file has no plugin.js") }
        let bytes: Data
        do {
            bytes = try archive.contents(of: "plugin.js", limit: SkyStream.maxSkyBytes) ?? Data()
        } catch ZipArchive.Failure.tooLarge {
            throw Failure(message: "plugin.js is larger than 4 MB")
        } catch {
            throw Failure(message: "The .sky file could not be read: \(error.localizedDescription)")
        }
        guard let text = String(data: bytes, encoding: .utf8) else {
            throw Failure(message: "plugin.js is not UTF-8 text")
        }
        return text
    }

    /// The provider code a SkyStream plugin runs as: the adapter, the plugin in a function that has its `manifest`
    /// (`manifestJSON`, the entry's `skystream` object), and the Nuvio export. Each line break is `\n`.
    public static func compose(manifestJSON: String, pluginJS: String) -> String {
        adapter
            + "\n;(function (manifest) {\n"
            + pluginJS
            + "\n;module.exports = __yorinSky.provider(manifest, function () { return { search: typeof search === "
            + "'function' ? search : undefined, load: typeof load === 'function' ? load : undefined, loadStreams: "
            + "typeof loadStreams === 'function' ? loadStreams : undefined }; });\n"
            + "})("
            + manifestJSON
            + ");\n"
    }
}

public extension NuvioProvider {
    /// A provider from its manifest entry and stored script: a Nuvio script as it is, a SkyStream `plugin.js` behind
    /// the adapter.
    init(id: String, entry: NuvioProviderEntry, script: String) {
        let code = entry.skystreamJSON.map { SkyStreamPlugin.compose(manifestJSON: $0, pluginJS: script) } ?? script
        self.init(id: id, name: entry.name, code: code, wantsSeries: entry.wantsSeries)
    }
}
