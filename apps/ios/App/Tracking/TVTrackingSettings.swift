import AuthenticationServices
import SwiftUI

/// Settings › Tracking › Movies & TV: Trakt and Simkl rows with their initials as the logo. Trakt logs in in a
/// browser sheet, or with "Paste a code instead"; Simkl with a PIN entered on simkl.com.
struct TVTrackingSection: View {
    @Environment(AppModel.self) private var app
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @State private var loggingIn: TrackerID?
    @State private var pastingCode = false
    @State private var simklPin = false
    @State private var confirmingLogOut: TrackerID?
    @State private var error: String?

    var body: some View {
        Section {
            ForEach(TrackerID.tvTrackers) { tracker in
                row(tracker)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.red)
            }
        } header: {
            Text("Movies & TV")
        } footer: {
            Text("Trakt and Simkl follow the movies and shows you watch: scrobbling, history, watchlist and ratings.")
        }
        .themedRows()
        .sheet(isPresented: $pastingCode) {
            TraktCodeLoginSheet().formSheetSizing()
        }
        .sheet(isPresented: $simklPin) {
            SimklDeviceLoginSheet().formSheetSizing()
        }
        .confirmationDialog(
            "Log out of \(confirmingLogOut?.name ?? "")?",
            isPresented: Binding(get: { confirmingLogOut != nil }, set: {
                if !$0 {
                    confirmingLogOut = nil
                }
            }),
            titleVisibility: .visible
        ) {
            Button("Log out", role: .destructive) {
                if let tracker = confirmingLogOut {
                    app.tracking.logOut(tracker)
                    app.tracking.clearExpiredLogin(tracker)
                }
            }
        } message: {
            Text("Linked titles stay linked here, but stop syncing until you log in again.")
        }
    }

    private func row(_ tracker: TrackerID) -> some View {
        let loggedIn = app.tracking.isLoggedIn(tracker)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                TrackerLogo(tracker: tracker, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tracker.name).font(.body.weight(.semibold))
                    if loggedIn {
                        Text(app.tvTracking.username(tracker).map { "Logged in as \($0)" } ?? "Logged in")
                            .font(.caption).foregroundStyle(.secondary)
                    } else if app.tracking.expiredLogins.contains(tracker) {
                        Label("Login expired · log in again", systemImage: "exclamationmark.circle.fill")
                            .font(.caption).foregroundStyle(.orange)
                    } else {
                        Text("Not logged in").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if loggingIn == tracker {
                    ProgressView()
                } else if loggedIn {
                    Button("Log out", role: .destructive) { confirmingLogOut = tracker }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.borderless)
                } else {
                    Button("Log in") { logIn(tracker) }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                }
            }
            if tracker == .trakt, !loggedIn, loggingIn != tracker {
                Button("Paste a code instead") { pastingCode = true }
                    .font(.footnote)
                    .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 4)
        .accessibilityIdentifier("tv-tracker-\(tracker.shortName)")
    }

    private func logIn(_ tracker: TrackerID) {
        if tracker == .simkl {
            simklPin = true
            return
        }
        loggingIn = tracker
        Task {
            defer { loggingIn = nil }
            do {
                try await app.tvTracking.logInToTrakt(with: webAuthenticationSession)
                error = nil
            } catch let failure as ASWebAuthenticationSessionError where failure.code == .canceledLogin {
                // Closed the sheet.
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// "Paste a code instead": opens Trakt's authorize page with the out-of-band redirect, then takes the code it shows.
private struct TraktCodeLoginSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var code = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button("Open Trakt to get a code", systemImage: "safari") {
                        openURL(app.tvTracking.traktCodeLoginURL())
                    }
                } footer: {
                    Text("Allow access on Trakt, then copy the code it shows and paste it here.")
                }
                Section {
                    TextField("Code", text: $code)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Log in to Trakt")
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
                            .disabled(code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
                try await app.tvTracking.finishTraktLogin(code: code)
                Haptics.play(.success)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// Simkl's OAuth 2.0 device login: shows the code, opens simkl.com/pin with it prefilled and polls until it's
/// approved. An expired code starts again with a fresh one.
private struct SimklDeviceLoginSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var pin: SimklDeviceCode?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if let pin {
                    Text("Approve this code on Simkl").font(.headline)
                    Text(pin.userCode)
                        .font(.system(size: 40, weight: .bold, design: .monospaced))
                        .textSelection(.enabled)
                        .accessibilityIdentifier("simkl-pin")
                    Button("Open simkl.com/pin") {
                        if let url = URL(string: pin.verificationURL) {
                            openURL(url)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Waiting for Simkl…").font(.footnote).foregroundStyle(.secondary)
                    }
                } else if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                } else {
                    ProgressView()
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Log in to Simkl")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task { await run() }
        }
    }

    /// Requests a code and polls it every `interval` seconds (5 more after each `slow_down`); restarts when the code
    /// expires, stops when the user declines.
    private func run() async {
        while !Task.isCancelled {
            do {
                let pin = try await app.tvTracking.simkl.requestDeviceCode()
                self.pin = pin
                error = nil
                var interval = max(pin.interval, 1)
                let deadline = Date().addingTimeInterval(TimeInterval(pin.expiresIn))
                polling: while !Task.isCancelled, Date() < deadline {
                    try await Task.sleep(for: .seconds(interval))
                    switch try await app.tvTracking.pollSimkl(pin.deviceCode) {
                    case .token:
                        Haptics.play(.success)
                        dismiss()
                        return
                    case .pending:
                        continue
                    case .slowDown:
                        interval += 5
                    case .expired:
                        break polling
                    case .denied:
                        self.pin = nil
                        error = "The Simkl login was declined."
                        return
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                pin = nil
                self.error = error.localizedDescription
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }
}
