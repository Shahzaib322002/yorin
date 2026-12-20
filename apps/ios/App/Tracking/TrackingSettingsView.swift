import AuthenticationServices
import SwiftUI

/// J2K's Tracking settings, laid out as Aidoku's tracking page: connected trackers with their
/// account and options, trackers you can log in to, and the ones still to come.
struct TrackingSettingsView: View {
    /// Off when shown in a sheet, where the app's pages can't be pushed.
    var showsLibraryTracking = true

    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    /// The tracker just logged in to, offered "Track your library" once.
    @State private var offeringLibrary: TrackerID?
    @State private var error: String?
    @State private var loggingIn: TrackerID?
    @State private var confirmingLogOut: TrackerID?
    @State private var passwordLogin: TrackerID?

    var body: some View {
        let available = TrackerID.mangaTrackers.filter(\.isAvailable)
        let connected = available.filter { app.tracking.isLoggedIn($0) }
        let disconnected = available.filter { !app.tracking.isLoggedIn($0) }
        List {
            if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                .themedRows()
            }
            optionsSection
            if !connected.isEmpty {
                Section {
                    ForEach(connected) { tracker in
                        connectedCard(tracker)
                    }
                } header: {
                    Text("Connected")
                } footer: {
                    Text("Progress is sent to trackers automatically when you finish a chapter.")
                }
                .themedRows()
                if showsLibraryTracking {
                    Section {
                        NavigationLink(value: Route.trackLibrary(nil)) {
                            Label("Track your library", systemImage: "link.badge.plus")
                        }
                    } footer: {
                        Text("Find every library series on a tracker and link them in a few taps.")
                    }
                    .themedRows()
                }
            }
            if !disconnected.isEmpty {
                Section {
                    ForEach(disconnected) { tracker in
                        disconnectedRow(tracker)
                    }
                } header: {
                    Text(connected.isEmpty ? "Trackers" : "Available")
                } footer: {
                    if connected.isEmpty {
                        Text("Log in to keep your reading progress, scores and dates in sync.")
                    }
                }
                .themedRows()
            }
            TVTrackingSection()
            HardcoverTrackingSection()
            if MediaModeStore.shared.novelsEnabled {
                NovelSiteTrackingSection()
            }
            Section {
                ForEach(TrackerID.mangaTrackers.filter { !$0.isAvailable }) { tracker in
                    HStack(spacing: 14) {
                        TrackerLogo(tracker: tracker, size: 34)
                            .saturation(0.2)
                            .opacity(0.7)
                        Text(tracker.name).foregroundStyle(.secondary)
                        Spacer()
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(tracker.name), coming soon")
                }
            } header: {
                Text("Coming soon")
            } footer: {
                Text("Shikimori and Bangumi need their own app registration; Komga, Kavita and Suwayomi "
                    + "track your own servers.")
            }
            .themedRows()
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Tracking")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
        .sheet(item: $passwordLogin) { tracker in
            TrackerLoginSheet(tracker: tracker).formSheetSizing()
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
                }
            }
        } message: {
            Text("Linked series stay linked here, but stop syncing until you log in again.")
        }
        .onChange(of: connected) { old, new in
            guard showsLibraryTracking, let tracker = new.first(where: { !old.contains($0) }) else { return }
            Task { await offerLibraryTracking(tracker) }
        }
        .alert(
            "Link your library to \(offeringLibrary?.name ?? "")?",
            isPresented: Binding(get: { offeringLibrary != nil }, set: {
                if !$0 {
                    offeringLibrary = nil
                }
            })
        ) {
            Button("Track your library") {
                if let tracker = offeringLibrary {
                    navigate(.trackLibrary(tracker))
                }
            }
            Button("Not now", role: .cancel) {}
        } message: {
            Text(
                "Find the series in your library on \(offeringLibrary?.name ?? "the tracker") "
                    + "and link them in a few taps."
            )
        }
    }

    /// Right after a login, once per tracker, when the library has series.
    private func offerLibraryTracking(_ tracker: TrackerID) async {
        let key = "library_tracking_offered"
        var offered = Set(UserDefaults.standard.array(forKey: key) as? [Int] ?? [])
        guard !offered.contains(tracker.rawValue) else { return }
        let library = await (try? app.database.library()) ?? []
        guard !library.isEmpty else { return }
        offered.insert(tracker.rawValue)
        UserDefaults.standard.set(offered.sorted(), forKey: key)
        offeringLibrary = tracker
    }

    // MARK: Rows

    /// J2K's tracking switches, Tachiyomi's refresh during library updates, and Aidoku's sync
    /// of read chapters from trackers.
    @ViewBuilder
    private var optionsSection: some View {
        @Bindable var options = app.tracking.options
        Section {
            Toggle("Update progress after reading", isOn: $options.autoUpdateTrack)
            Toggle("Update progress when marking chapters read", isOn: $options.trackMarkedAsRead)
            ScoreSyncToggle()
            MediaTrackUpdatePicker()
        } header: {
            Text("Sending")
        }
        .themedRows()
        Section {
            Toggle("Refresh tracking on library update", isOn: $options.refreshOnLibraryUpdate)
            Picker("Mark chapters read from trackers", selection: $options.readSyncMode) {
                ForEach(TrackerReadSyncMode.allCases) { Text($0.title).tag($0) }
            }
        } header: {
            Text("Receiving")
        } footer: {
            Text("Status, score, progress and dates changed on a tracker's website show here when a "
                + "series or its tracking opens. When a tracker is further along, Ask offers to mark "
                + "the chapters read on the series page.")
        }
        .themedRows()
    }

    private func connectedCard(_ tracker: TrackerID) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                TrackerLogo(tracker: tracker, size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(tracker.name).font(.headline)
                    HStack(spacing: 5) {
                        Circle().fill(.green).frame(width: 7, height: 7)
                        Text(accountText(tracker)).font(.caption).foregroundStyle(.secondary).adaptiveLineLimit(1)
                    }
                }
                Spacer()
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.title3)
            }
            .accessibilityElement(children: .combine)
            Divider()
            if tracker == .aniList {
                LabeledContent("Score format", value: scoreFormatTitle(app.tracking.aniListScoreFormat))
                    .font(.subheadline)
            }
            LabeledContent(
                "Sync",
                value: app.tracking.options.autoUpdateTrack ? "After each chapter" : "Manual"
            ).font(.subheadline)
            Button("Log out", role: .destructive) { confirmingLogOut = tracker }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderless)
        }
        .padding(.vertical, 6)
    }

    private func disconnectedRow(_ tracker: TrackerID) -> some View {
        HStack(spacing: 14) {
            TrackerLogo(tracker: tracker, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(tracker.name).font(.body.weight(.semibold))
                if app.tracking.expiredLogins.contains(tracker) {
                    Label("Login expired · log in again", systemImage: "exclamationmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    Text("Not logged in").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if loggingIn == tracker {
                ProgressView()
            } else {
                Button("Log in") {
                    if tracker.usesPasswordLogin {
                        passwordLogin = tracker
                    } else {
                        logIn(tracker)
                    }
                }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 4)
    }

    private func accountText(_ tracker: TrackerID) -> String {
        switch tracker {
        case .myAnimeList: app.tracking.malUserName.map { "Logged in as \($0)" } ?? "Logged in"
        case .aniList: app.tracking.aniListUserID.map { "Logged in · user \($0)" } ?? "Logged in"
        case .kitsu: app.tracking.kitsuUserName.map { "Logged in as \($0)" } ?? "Logged in"
        case .mangaUpdates: app.tracking.mangaUpdatesUserName.map { "Logged in as \($0)" } ?? "Logged in"
        default: "Logged in"
        }
    }

    private func scoreFormatTitle(_ format: AniListScoreFormat) -> String {
        switch format {
        case .point100: "100 point"
        case .point10: "10 point"
        case .point10Decimal: "10 point decimal"
        case .point5: "5 stars"
        case .point3: "3 smileys"
        }
    }

    private func logIn(_ tracker: TrackerID) {
        loggingIn = tracker
        Task {
            defer { loggingIn = nil }
            do {
                try await app.tracking.logIn(tracker, with: webAuthenticationSession)
                error = nil
            } catch let failure as ASWebAuthenticationSessionError where failure.code == .canceledLogin {
                // MAL never comes back when the client's redirect URL isn't this app's; closing
                // the sheet is all the user sees.
                if tracker == .myAnimeList {
                    self.error = "MyAnimeList didn't return to the app. In your MAL API client settings, "
                        + "the App Redirect URL must be \(MyAnimeListAPI.redirectURI)"
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
