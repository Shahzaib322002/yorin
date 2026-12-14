import Foundation
import MangaCore
import Observation

/// Receive from iPhone: one open offer (QR code and address), the listener, and the result. The offer lasts five
/// minutes and takes exactly one transfer; "Show a new code" opens another.
@MainActor
@Observable
final class TVTransferController {
    enum State: Equatable {
        case idle
        case starting
        case waiting(invite: String, host: String, port: Int, expiresAt: Date)
        case importing
        case done(TVTransferSummary)
        case failed(String)
    }

    private(set) var state = State.idle
    @ObservationIgnored private var server: TVTransferServer?
    @ObservationIgnored private var expiry: Task<Void, Never>?

    func start(model: TVModel) async {
        stop()
        state = .starting
        guard let host = TVTransferLAN.currentIPv4() else {
            state = .failed("The Apple TV isn't on a Wi-Fi or Ethernet network.")
            return
        }
        let session = TVTransferSession()
        let box = Receiver(self, model)
        let server = TVTransferServer(session: session) { plain in
            Task { @MainActor in await box.received(plain) }
        }
        // Held before the await, so leaving the screen (or a second start) while the listener starts can stop it.
        self.server = server
        do {
            let port = try await server.start()
            guard self.server === server else {
                server.stop()
                return
            }
            state = .waiting(
                invite: session.invite(host: host, port: port).uri,
                host: host,
                port: port,
                expiresAt: session.expiresAt
            )
            expiry = Task { [weak self] in
                try? await Task.sleep(for: .seconds(TVTransferSession.ttl + 1))
                guard !Task.isCancelled, let self, case .waiting = state else { return }
                stop()
                state = .failed("The code expired.")
            }
        } catch {
            guard self.server === server else { return }
            self.server = nil
            state = .failed(error.localizedDescription)
        }
    }

    func stop() {
        server?.stop()
        server = nil
        expiry?.cancel()
        expiry = nil
    }

    private func finish(_ plain: Data, model: TVModel) async {
        expiry?.cancel()
        state = .importing
        do {
            state = try await .done(model.importTransfer(plain))
        } catch {
            state = .failed("Couldn't read what the iPhone sent: \(error.localizedDescription)")
        }
    }

    private struct Receiver: @unchecked Sendable {
        let controller: TVTransferController
        let model: TVModel

        init(_ controller: TVTransferController, _ model: TVModel) {
            self.controller = controller
            self.model = model
        }

        @MainActor
        func received(_ plain: Data) async {
            await controller.finish(plain, model: model)
        }
    }
}
