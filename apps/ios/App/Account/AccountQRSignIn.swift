import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit
import VisionKit
import YorinAccount

/// "Sign in with another phone" on this device: shows a `yorin://login?code=` QR and the pair code, and waits
/// (polling every 2 s, up to the code's 5 minutes) for a signed-in phone to approve it.
struct ShowLoginCodeView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @State private var start: DeviceLoginStart?
    @State private var status = Status.loading
    @State private var attempt = 0

    enum Status: Equatable {
        case loading, waiting, signingIn, expired, failed(String)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Text("On a phone that's signed in to Yorin, open Settings › Yorin account › Approve a sign-in and scan "
                    + "this code.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                ZStack {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(Color.white)
                    if let start, status == .waiting || status == .signingIn {
                        QRCodeImage(text: start.link)
                            .padding(18)
                            .opacity(status == .signingIn ? 0.2 : 1)
                        if status == .signingIn {
                            ProgressView().controlSize(.large).tint(.black)
                        }
                    } else if status == .loading {
                        ProgressView().tint(.black)
                    } else {
                        Image(systemName: "qrcode").font(.system(size: 80)).foregroundStyle(.black.opacity(0.15))
                    }
                }
                .frame(width: 260, height: 260)
                .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
                .accessibilityLabel("Sign-in code")

                if let start, status == .waiting || status == .signingIn {
                    VStack(spacing: 4) {
                        Text("Check that the phone shows")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Text(start.pairCode.map(String.init).joined(separator: " "))
                            .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(palette.primary)
                            .accessibilityLabel("Pair code \(start.pairCode)")
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            let left = max(0, Int(start.expiresAt.timeIntervalSince(context.date)))
                            Text("Expires in \(left / 60):\(String(format: "%02d", left % 60))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                switch status {
                case .expired:
                    message("The code expired.", retry: true)
                case let .failed(text):
                    message(text, retry: true)
                default:
                    EmptyView()
                }
            }
            .padding(24)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
        }
        .themedBackground()
        .navigationTitle("Sign in with a phone")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
        .task(id: attempt) { await run() }
    }

    private func message(_ text: String, retry: Bool) -> some View {
        VStack(spacing: 10) {
            Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if retry {
                Button("Show a new code") { attempt += 1 }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private func run() async {
        status = .loading
        start = nil
        do {
            let start = try await app.account.startDeviceLogin()
            self.start = start
            status = .waiting
            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(2))
                if Date() > start.expiresAt.addingTimeInterval(5) {
                    status = .expired
                    return
                }
                switch try await app.account.pollDeviceLogin(code: start.code) {
                case .pending:
                    continue
                case .expired:
                    status = .expired
                    return
                case let .approved(tokenHash):
                    status = .signingIn
                    try await app.account.completeDeviceSignIn(tokenHash: tokenHash, app: app)
                    Haptics.play(.success)
                    dismiss()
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

/// A crisp QR code for `text`.
struct QRCodeImage: View {
    let text: String

    var body: some View {
        if let image = Self.render(text) {
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
        }
    }

    static func render(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

/// The phone side: scan the code another device shows (or open its `yorin://login` link), then approve.
struct ApproveSignInView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @State private var code: String?
    @State private var step = Step.scan

    enum Step: Equatable {
        case scan, confirm, approving, approved(DeviceLoginApproval), failed(String)
    }

    init(code: String?) {
        _code = State(initialValue: code)
        _step = State(initialValue: code == nil ? .scan : .confirm)
    }

    var body: some View {
        List {
            switch step {
            case .scan:
                Section {
                    if DataScannerViewController.isSupported, DataScannerViewController.isAvailable {
                        QRScanner { found($0) }
                            .frame(height: 320)
                            .listRowInsets(EdgeInsets())
                    } else {
                        Label("The camera isn't available here.", systemImage: "camera.fill")
                            .foregroundStyle(.secondary)
                    }
                    Button("Paste the code's link") { found(UIPasteboard.general.string ?? "") }
                } footer: {
                    Text("On the new device, choose Sign in with your phone, then scan the code it shows.")
                }
                .themedRows()
            case .confirm, .approving:
                Section {
                    VStack(spacing: 12) {
                        Image(systemName: "person.badge.key.fill")
                            .font(.system(size: 40))
                            .foregroundStyle(palette.primary)
                        Text("Sign in on a new device?").font(.title3.weight(.semibold))
                        Text("It gets full access to your Yorin account as \(app.account.displayName). Only approve a "
                            + "code you just opened on your own device.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button {
                            approve()
                        } label: {
                            Group {
                                if step == .approving {
                                    ProgressView().tint(palette.onPrimary)
                                } else {
                                    Text("Approve").font(.body.weight(.semibold))
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 24)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(step == .approving)
                        Button("Not now", role: .cancel) { dismiss() }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                .themedRows()
            case let .approved(approval):
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundStyle(.green)
                        Text(approval.deviceName.isEmpty ? "Signed in" : "Signed in on \(approval.deviceName)")
                            .font(.title3.weight(.semibold))
                            .multilineTextAlignment(.center)
                        if let pair = approval.pairCode {
                            Text("It should show \(pair). If it doesn't, remove it in Devices.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        Button("Done") { dismiss() }.buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                .themedRows()
            case let .failed(message):
                Section {
                    Text(message).foregroundStyle(.secondary)
                    Button("Scan again") {
                        code = nil
                        step = .scan
                    }
                }
                .themedRows()
            }
        }
        .themedBackground()
        .navigationTitle("Approve a sign-in")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }
            }
        }
    }

    private func found(_ text: String) {
        guard step == .scan else { return }
        if let found = DeviceLoginStart.code(from: text) {
            Haptics.play(.success)
            code = found
            step = .confirm
        } else {
            step = .failed("That isn't a Yorin sign-in code.")
        }
    }

    private func approve() {
        guard let code else { return }
        step = .approving
        Task {
            do {
                step = try await .approved(app.account.approve(code: code))
                Haptics.play(.success)
            } catch {
                step = .failed(error.localizedDescription)
            }
        }
    }
}

extension View {
    /// Opens `yorin://login?code=` links (a QR scanned with the Camera app) as an approval while signed in.
    func accountLinks() -> some View {
        modifier(AccountLinks())
    }
}

private struct AccountLinks: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        @Bindable var account = app.account
        content
            .onOpenURL { url in
                guard app.account.isSignedIn else { return }
                _ = app.account.handle(url: url)
            }
            .sheet(item: Binding(
                get: { account.pendingApprovalCode.map(PendingCode.init) },
                set: { account.pendingApprovalCode = $0?.code }
            )) { pending in
                NavigationStack { ApproveSignInView(code: pending.code) }
                    .environment(app)
                    .themedRoot()
            }
    }
}

private struct PendingCode: Identifiable {
    let code: String

    var id: String {
        code
    }
}
