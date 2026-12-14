import NovelCore
import SwiftUI

/// Settings › Tracking › Books: Hardcover with a pasted API token.
struct HardcoverTrackingSection: View {
    @Environment(AppModel.self) private var app
    @State private var pasting = false
    @State private var confirmingLogOut = false

    private var hardcover: HardcoverTracker {
        app.tracking.hardcover
    }

    var body: some View {
        Section {
            HStack(spacing: 14) {
                TrackerLogo(tracker: .hardcover, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(TrackerID.hardcover.name).font(.body.weight(.semibold))
                    if hardcover.isLoggedIn {
                        Text(hardcover.username.isEmpty ? "Logged in" : "Logged in as \(hardcover.username)")
                            .font(.caption).foregroundStyle(.secondary)
                    } else if app.tracking.expiredLogins.contains(.hardcover) {
                        Label("Token expired · paste a new one", systemImage: "exclamationmark.circle.fill")
                            .font(.caption).foregroundStyle(.orange)
                    } else {
                        Text("Not logged in").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if hardcover.isLoggedIn {
                    Button("Log out", role: .destructive) { confirmingLogOut = true }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.borderless)
                } else {
                    Button("Paste token") { pasting = true }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("hardcover-row")
        } header: {
            Text("Books")
        } footer: {
            Text("Hardcover tracks books: status, rating and progress by pages. Make a personal API token on "
                + "hardcover.app and paste it here; it stays in the Keychain on this device.")
        }
        .themedRows()
        .sheet(isPresented: $pasting) { HardcoverTokenSheet().formSheetSizing() }
        .confirmationDialog("Log out of Hardcover?", isPresented: $confirmingLogOut, titleVisibility: .visible) {
            Button("Log out", role: .destructive) {
                app.tracking.logOut(.hardcover)
                app.tracking.clearExpiredLogin(.hardcover)
            }
        } message: {
            Text("Linked books stay linked here, but stop syncing until you log in again.")
        }
    }
}

/// "Paste your token": the token is checked with `me` before it is kept.
private struct HardcoverTokenSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var token = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button("Get your token", systemImage: "safari") {
                        if let url = URL(string: Hardcover.tokenURL) {
                            openURL(url)
                        }
                    }
                } footer: {
                    Text("Hardcover opens its key form with read:me, read:library, write:library and read:catalog "
                        + "ticked. Make the token, copy it and paste it below.")
                }
                Section {
                    SecureField("API token", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Log in to Hardcover")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if working {
                        ProgressView()
                    } else {
                        Button("Log in") { submit() }
                            .disabled(Hardcover.cleanToken(token).isEmpty)
                    }
                }
            }
        }
    }

    private func submit() {
        working = true
        Task {
            defer { working = false }
            do {
                try await app.tracking.hardcover.logIn(token: token)
                app.tracking.clearExpiredLogin(.hardcover)
                Haptics.play(.success)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
