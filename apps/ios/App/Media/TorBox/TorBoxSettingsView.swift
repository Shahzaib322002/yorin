import MediaCore
import SwiftUI

/// Settings › Watching › TorBox (the desktop's Debrid › TorBox, `docs/TORBOX.md`): paste the API key, it is checked
/// with TorBox and kept in the Keychain; the page then shows the plan. With a key, cached torrents play as "TB ⚡";
/// an uncached torrent can be sent to TorBox from its stream row, then played once cached. Settings search finds
/// this page ("TorBox", "debrid").
struct TorBoxSettingsView: View {
    private let torbox = TorBoxService.shared
    @State private var key = ""
    @State private var busy = false
    @State private var error: String?
    @State private var accountError: String?

    var body: some View {
        Form {
            if torbox.connected {
                Section {
                    LabeledContent("TorBox", value: accountError == nil ? accountLine : "Couldn't check")
                    Button("Remove API key", role: .destructive) {
                        torbox.disconnect()
                        accountError = nil
                    }
                    .accessibilityIdentifier("settings.torbox.remove")
                } footer: {
                    Text(accountError ?? "Torrents your add-ons return that TorBox has cached play from TorBox's "
                        + "servers as \"TB ⚡\" streams, before any peer-to-peer torrent.")
                }
                .themedRows()
            } else {
                Section {
                    SecureField("API key", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.password)
                        .accessibilityIdentifier("settings.torbox.key")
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
                    Text(error ?? "Paste your API key from torbox.app › Settings. TorBox streams the torrents your "
                        + "add-ons return from its own servers when it has them cached: fast, and no peer to peer. "
                        + "The key stays in the Keychain and is only sent to TorBox.")
                }
                .themedRows()
            }
        }
        .themedBackground()
        .navigationTitle("TorBox")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard torbox.connected, torbox.account == nil else { return }
            do {
                try await torbox.refreshAccount()
            } catch {
                accountError = error.localizedDescription
            }
        }
    }

    /// "Pro plan · until 5 Jan 2027".
    private var accountLine: String {
        guard let account = torbox.account else { return "Connected" }
        let plan = account.planName.map { "\($0) plan" } ?? "Connected"
        guard let raw = account.premiumExpiresAt, let date = ISO8601DateFormatter().date(from: raw) else { return plan }
        return "\(plan) · until \(date.formatted(date: .abbreviated, time: .omitted))"
    }

    private func connect() async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            try await torbox.connect(key: key)
            key = ""
            accountError = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
