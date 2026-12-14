import SwiftUI

/// "Sign in to Trakt" / "Sign in to Simkl": a code and a QR to the activation page, shown full screen until the phone
/// approves it. The TV polls on its own; Menu or Cancel closes it.
struct TVDeviceLoginView: View {
    @Environment(TVModel.self) private var model
    let tracker: TrackerID
    let close: () -> Void
    @State private var login: TVDeviceLogin?

    var body: some View {
        VStack(spacing: TVTheme.space5) {
            Text("Sign in to \(tracker.name)").font(TVTheme.Fonts.headline).foregroundStyle(TVTheme.text)
            content
            Button(login?.phase == .done ? "Done" : "Cancel") {
                login?.stop()
                close()
            }
            .tvFocusable("login.close")
        }
        .padding(TVTheme.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            let created = TVDeviceLogin(tracker: tracker, model: model)
            login = created
            created.start()
        }
        .onDisappear { login?.stop() }
    }

    @ViewBuilder
    private var content: some View {
        switch login?.phase ?? .requesting {
        case .requesting:
            ProgressView().frame(height: 360)
        case let .waiting(code, url):
            HStack(spacing: TVTheme.space6 * 2) {
                VStack(alignment: .leading, spacing: TVTheme.space3) {
                    Text("On your phone, open").font(TVTheme.Fonts.body).foregroundStyle(TVTheme.secondary)
                    Text(Self.display(url)).font(TVTheme.Fonts.rowTitle).foregroundStyle(TVTheme.text)
                    Text("and enter").font(TVTheme.Fonts.body).foregroundStyle(TVTheme.secondary)
                    Text(code)
                        .font(.system(size: 84, weight: .bold, design: .monospaced))
                        .foregroundStyle(TVTheme.text)
                        .tracking(6)
                    Text("This screen closes by itself once you approve.")
                        .font(TVTheme.Fonts.caption).foregroundStyle(TVTheme.secondary)
                }
                TVQRCode(text: url)
                    .frame(width: 320, height: 320)
                    .accessibilityLabel("QR code for \(url)")
            }
        case .done:
            Label("Signed in to \(tracker.name)", systemImage: "checkmark.circle.fill")
                .font(TVTheme.Fonts.rowTitle).foregroundStyle(TVTheme.text).frame(height: 240)
        case let .failed(message):
            VStack(spacing: TVTheme.space3) {
                Text(message).font(TVTheme.Fonts.body).foregroundStyle(TVTheme.secondary)
                    .multilineTextAlignment(.center).frame(maxWidth: 900)
                Button("Show a new code") { login?.start() }.tvFocusable("login.retry")
            }
            .frame(height: 240)
        }
    }

    private static func display(_ url: String) -> String {
        let trimmed = url.split(separator: "?").first.map(String.init) ?? url
        return trimmed.replacingOccurrences(of: "https://", with: "")
    }
}
