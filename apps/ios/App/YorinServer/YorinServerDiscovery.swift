import Foundation
import Network
import Observation

/// Yorin servers advertising `_yorin._tcp` on this network ("Found on your network").
@MainActor
@Observable
final class YorinServerDiscovery {
    struct Found: Identifiable, Hashable {
        let name: String
        let endpoint: NWEndpoint

        var id: String {
            name
        }
    }

    private(set) var found: [Found] = []
    private(set) var searching = false
    @ObservationIgnored private var browser: NWBrowser?

    func start() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjour(type: "_yorin._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let items = results.compactMap { result -> Found? in
                guard case let .service(name, _, _, _) = result.endpoint else { return nil }
                return Found(name: name, endpoint: result.endpoint)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            Task { @MainActor in self?.found = items }
        }
        browser.stateUpdateHandler = { [weak self] state in
            if case .failed = state {
                Task { @MainActor in self?.searching = false }
            }
        }
        browser.start(queue: .main)
        self.browser = browser
        searching = true
    }

    func stop() {
        browser?.cancel()
        browser = nil
        searching = false
    }

    /// The service's `http://ip:port`, found by connecting to it once (IPv4, so the address can be typed again).
    nonisolated static func address(of endpoint: NWEndpoint) async -> String? {
        await withCheckedContinuation { continuation in
            let parameters = NWParameters.tcp
            (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
            let connection = NWConnection(to: endpoint, using: parameters)
            let once = Once()
            let finish: @Sendable (String?) -> Void = { value in
                guard once.take() else { return }
                connection.cancel()
                continuation.resume(returning: value)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if case let .hostPort(host, port)? = connection.currentPath?.remoteEndpoint {
                        let text = "\(host)".split(separator: "%").first.map(String.init) ?? "\(host)"
                        finish("http://\(text):\(port.rawValue)")
                    } else {
                        finish(nil)
                    }
                case .failed, .cancelled:
                    finish(nil)
                default:
                    break
                }
            }
            connection.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) { finish(nil) }
        }
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false

        func take() -> Bool {
            lock.withLock {
                defer { done = true }
                return !done
            }
        }
    }
}
