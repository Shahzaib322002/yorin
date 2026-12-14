import SwiftUI
import YorinAccount

/// "Sign in with your phone": shows the `yorin://login?code=` QR and pair code and waits (polling every 2 s, up to
/// the code's 5 minutes) for a signed-in phone to approve it, as iOS's `ShowLoginCodeView`.
struct TVSignInView: View {
    @Environment(TVModel.self) private var model
    let close: () -> Void
    @State private var start: DeviceLoginStart?
    @State private var status = Status.loading
    @State private var attempt = 0

    enum Status: Equatable {
        case loading, waiting, signingIn, expired, unavailable, failed(String)
    }

    var body: some View {
        VStack(spacing: 28) {
            Text("Sign in with your phone").font(.largeTitle.bold())
            Text("On a phone signed in to Yorin, open Settings › Yorin account › Approve a sign-in and scan this code.")
                .font(.title3).foregroundStyle(TVTheme.secondary).multilineTextAlignment(.center)
            if let start, status == .waiting || status == .signingIn {
                TVQRCode(text: start.link).frame(width: 360, height: 360).opacity(status == .signingIn ? 0.3 : 1)
                Text("Check that the phone shows \(start.pairCode.map(String.init).joined(separator: " "))")
                    .font(.title3.monospacedDigit())
            } else if status == .loading || status == .signingIn {
                ProgressView().frame(height: 360)
            } else {
                Text(message).foregroundStyle(TVTheme.secondary).frame(height: 120)
                if status != .unavailable {
                    Button("Show a new code") { attempt += 1 }
                }
            }
            Button("Cancel", action: close)
        }
        .padding(TVTheme.margin)
        .task(id: attempt) { await run() }
    }

    private var message: String {
        switch status {
        case .expired: "The code expired."
        case .unavailable: "This build has no Yorin account configured."
        case let .failed(text): text
        default: ""
        }
    }

    private func run() async {
        status = .loading
        start = nil
        guard model.account.isAvailable else { status = .unavailable; return }
        do {
            let start = try await model.account.startDeviceLogin()
            self.start = start
            status = .waiting
            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(2))
                if Date() > start.expiresAt.addingTimeInterval(5) {
                    status = .expired; return
                }
                switch try await model.account.pollDeviceLogin(code: start.code) {
                case .pending:
                    continue
                case .expired:
                    status = .expired
                    return
                case let .approved(tokenHash):
                    status = .signingIn
                    try await model.account.completeDeviceSignIn(tokenHash: tokenHash, model: model)
                    model.setupDone = true
                    close()
                    return
                }
            }
        } catch is CancellationError {
            return
        } catch {
            status = .failed(error.localizedDescription)
        }
    }
}
