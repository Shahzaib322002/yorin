import Foundation
import MediaCore
import SourceRuntime

/// Aniyomi extensions on this iPhone, reaching the app's add-on pipeline (LocalAniyomiAddons): the hub keeps the
/// installed anime extensions here, StremioHub lists them as add-ons, and its client's requests to
/// `yorin-local://aniyomi/…` are answered in-process by `LocalAniyomiHTTP`.
final class LocalAniyomiBridge: Sendable {
    static let shared = LocalAniyomiBridge()

    private let state = LockedState()

    /// Set by the hub: the host calls go through, and the anime extensions served (empty while the beta is off).
    func configure(host: any LocalExtensionHost) {
        state.update { $0.addons = LocalAniyomiAddons(host: host) { LocalAniyomiBridge.shared.extensions } }
    }

    func setExtensions(_ extensions: [LocalInstalledExtension]) {
        state.update { $0.extensions = extensions.filter(\.isAnime) }
    }

    var extensions: [LocalInstalledExtension] {
        state.value.extensions
    }

    var addons: LocalAniyomiAddons? {
        state.value.addons
    }

    /// The anime extensions as installed add-ons, after the user's own (StremioHub.reload).
    func addonRefs(after position: Int) -> [StremioAddonRef] {
        extensions.enumerated().compactMap { index, ext in
            guard let data = try? JSONSerialization.data(withJSONObject: LocalAniyomiAddons.manifestObject(ext)),
                  let manifest = StremioManifest.parse(data) else { return nil }
            return StremioAddonRef(
                manifestURL: LocalAniyomiAddons.manifestURL(pkg: ext.pkgName),
                manifest: manifest,
                enabled: true,
                needsSetup: false,
                position: position + 1 + index
            )
        }
    }

    private final class LockedState: @unchecked Sendable {
        struct Value {
            var extensions: [LocalInstalledExtension] = []
            var addons: LocalAniyomiAddons?
        }

        private var stored = Value()
        private let lock = NSLock()

        var value: Value {
            lock.withLock { stored }
        }

        func update(_ change: (inout Value) -> Void) {
            lock.withLock { change(&stored) }
        }
    }
}

/// The add-on client's HTTP with the on-iPhone Aniyomi add-ons answered in-process.
struct LocalAniyomiHTTP: MediaHTTP {
    let inner: any MediaHTTP

    func get(_ url: String, headers: [String: String]) async throws -> MediaHTTPResponse {
        guard LocalAniyomiAddons.isLocal(url) else { return try await inner.get(url, headers: headers) }
        guard let addons = LocalAniyomiBridge.shared.addons else {
            return MediaHTTPResponse(status: 404, body: Data())
        }
        let reply = await addons.handle(url)
        return MediaHTTPResponse(status: reply.status, body: reply.body)
    }

    func send(_ method: MediaHTTPMethod, _ url: String, headers: [String: String], body: Data?) async throws
        -> MediaHTTPResponse {
        if method == .get {
            return try await get(url, headers: headers)
        }
        return try await inner.send(method, url, headers: headers, body: body)
    }
}
