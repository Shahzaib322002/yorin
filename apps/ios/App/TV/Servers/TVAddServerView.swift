import MediaCore
import SwiftUI

/// "Add a server": the address, a user name and a password for a Jellyfin or Emby server. The password is sent once
/// to sign in and is never stored; the server's token goes to the Keychain.
struct TVAddServerView: View {
    let close: () -> Void
    @Environment(TVModel.self) private var app
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var phase = Phase.idle

    enum Phase: Equatable {
        case idle
        case signingIn
        case failed(String)
        case done(String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: TVTheme.space3) {
            Text("Add a server").font(TVTheme.Fonts.headline).foregroundStyle(TVTheme.text)
            Text("Jellyfin and Emby. Use the address you open in a browser, for example http://192.168.1.20:8096.")
                .font(TVTheme.Fonts.body).foregroundStyle(TVTheme.secondary)
            TextField("Server address", text: $address)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            TextField("User name", text: $username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("Password", text: $password)
            switch phase {
            case let .failed(message):
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(TVTheme.Fonts.body).foregroundStyle(Color.orange).frame(maxWidth: 1300, alignment: .leading)
            case let .done(message):
                Label(message, systemImage: "checkmark.circle.fill")
                    .font(TVTheme.Fonts.bodyMedium).foregroundStyle(TVTheme.text)
            default:
                EmptyView()
            }
            HStack(spacing: TVTheme.space3) {
                if case .done = phase {} else {
                    Button(phase == .signingIn ? "Signing in…" : "Sign in") { Task { await signIn() } }
                        .buttonStyle(TVPrimaryButtonStyle())
                        .disabled(address.isEmpty || username.isEmpty || phase == .signingIn)
                        .tvFocusable("server.signin")
                }
                Button(isDone ? "Done" : "Cancel", action: close).tvFocusable("server.close")
            }
        }
        .font(TVTheme.Fonts.body)
        .padding(TVTheme.space6)
        .frame(maxWidth: 1400, maxHeight: .infinity, alignment: .leading)
        .frame(maxWidth: .infinity)
        .background(TVTheme.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        #if DEBUG
            .task {
                guard TVSeed.enabled, let state = TVSeed.value("-tvAddServerState") else { return }
                address = "http://192.168.1.20:8096"
                username = "viewer"
                phase = state == "error" ?
                    .failed("Couldn't reach that address. Check it and that this Apple TV is on the same network.")
                    : (state == "busy" ? .signingIn : .idle)
            }
        #endif
    }

    private var isDone: Bool {
        if case .done = phase {
            return true
        }
        return false
    }

    private func signIn() async {
        phase = .signingIn
        do {
            let record = try await app.servers.add(address: address, username: username, password: password)
            password = ""
            phase = .done("Added \(record.name)")
        } catch {
            phase = .failed(TVPlayerModel.text(error))
        }
    }
}
