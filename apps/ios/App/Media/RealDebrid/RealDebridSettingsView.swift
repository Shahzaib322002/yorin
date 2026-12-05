import MediaCore
import SwiftUI

/// Settings › Watching › Real-Debrid: paste the API key, it is checked with Real-Debrid and kept in the Keychain;
/// the page then shows the plan. With a key, the add-ons' torrents Real-Debrid has cached play as "RD ⚡" web
/// streams, before every P2P torrent. Settings search finds it ("Real-Debrid", "debrid"). Mirrors
/// `TorBoxSettingsView`.
struct RealDebridSettingsView: View {
    private let realdebrid = RealDebridService.shared
    @State private var key = ""
    @State private var busy = false
    @State private var error: String?
    @State private var accountError: String?

    var body: some View {
        Form {
            if realdebrid.connected {
                Section {
                    LabeledContent("Real-Debrid", value: accountError == nil ? accountLine : "Couldn't check")
                    Button("Remove API key", role: .destructive) {
                        realdebrid.disconnect()
                        accountError = nil
                    }
                    .accessibilityIdentifier("settings.realdebrid.remove")
                } footer: {
                    Text(accountError ?? "Torrents your add-ons return that Real-Debrid has cached play from "
                        + "Real-Debrid's servers as \"RD ⚡\" streams, before any peer-to-peer torrent.")
                }
                .themedRows()
            } else {
                Section {
                    SecureField("API key", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.password)
                        .accessibilityIdentifier("settings.realdebrid.key")
                    Button {
                        Task { await connect() }
                    } label: {
                        if busy {
                            ProgressView()
                        } else {
                            Text("Connect")
                        }
                    }
                    .disabled(busy || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } footer: {
                    Text(error ?? "Paste your API key from real-debrid.com › API tokens. Real-Debrid streams the "
                        + "torrents your add-ons return from its own servers when it has them cached: fast, and no "
                        + "peer to peer. The key stays in the Keychain and is only sent to Real-Debrid.")
                }
                .themedRows()
            }
        }
        .themedBackground()
        .navigationTitle("Real-Debrid")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard realdebrid.connected, realdebrid.account == nil else { return }
            do {
                try await realdebrid.refreshAccount()
            } catch {
                accountError = error.localizedDescription
            }
        }
    }

    /// "Premium plan · until 5 Jan 2027".
    private var accountLine: String {
        guard let account = realdebrid.account else { return "Connected" }
        let plan = account.planName.map { "\($0) plan" } ?? "Connected"
        guard let raw = account.expiration, let date = ISO8601DateFormatter().date(from: raw) else { return plan }
        return "\(plan) · until \(date.formatted(date: .abbreviated, time: .omitted))"
    }

    private func connect() async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            try await realdebrid.connect(key: key)
            key = ""
            accountError = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
