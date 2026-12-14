import AuthenticationServices
import MangaData
import SwiftUI
import YorinAccount

/// Settings › Yorin account: the beta switch, sign-in (Google, Discord, or another phone's QR approval), and when
/// signed in the profile, friend code, sync, devices, sharing, approvals, export, sign-out and deletion.
struct AccountSettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @Environment(\.palette) private var palette
    @State private var signingIn: AccountProvider?
    @State private var showingQRSignIn = false
    @State private var approving = false
    @State private var confirmingSignOut = false
    @State private var deleting = false
    @State private var deleteText = ""
    @State private var exportFile: ExportFile?
    @State private var exporting = false
    @State private var error: String?
    @State private var name = ""
    @FocusState private var editingName: Bool

    private var account: AccountController {
        app.account
    }

    var body: some View {
        @Bindable var account = account
        Form {
            Section {
                Toggle(isOn: $account.enabled) {
                    SettingsLabel(
                        "Yorin account (beta)",
                        subtitle: "Cloud backup and sync, friends",
                        systemImage: "person.crop.circle.fill",
                        color: .indigo
                    )
                }
                .disabled(!account.isAvailable)
            } footer: {
                Text(account.isAvailable
                    ? "Optional. Yorin works fully without an account. Signing in keeps your library, progress and "
                    + "categories safe and the same on all your devices. Tracker logins, add-on links and "
                    + "downloads stay on this device."
                    : "Accounts aren't set up in this build.")
            }
            .themedRows()

            if account.enabled, account.isAvailable {
                if account.isSignedIn {
                    signedIn
                } else {
                    signedOut
                }
            }
        }
        .navigationTitle("Yorin account")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
        .task {
            name = account.displayName
            guard account.isSignedIn else { return }
            await account.refreshCounts(app: app)
            await account.refreshProfile()
            name = account.displayName
        }
        .onChange(of: account.profile?.displayName) { _, _ in
            if !editingName {
                name = account.displayName
            }
        }
        .sheet(isPresented: $showingQRSignIn) {
            NavigationStack { ShowLoginCodeView() }
        }
        .sheet(isPresented: $approving) {
            NavigationStack { ApproveSignInView(code: nil) }
        }
        .sheet(item: $exportFile) { file in
            ShareSheet(items: [file.url])
        }
        .confirmationDialog(
            "Sign out of your Yorin account?",
            isPresented: $confirmingSignOut,
            titleVisibility: .visible
        ) {
            Button("Sign out", role: .destructive) {
                Task { await account.signOut(app: app) }
            }
        } message: {
            Text("Your library stays on this device. Sign in again any time to keep syncing.")
        }
        .alert("Delete your account?", isPresented: $deleting) {
            TextField("DELETE", text: $deleteText)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
            Button("Delete account", role: .destructive) { deleteAccount() }
                .disabled(deleteText != "DELETE")
            Button("Cancel", role: .cancel) { deleteText = "" }
        } message: {
            Text("This deletes your Yorin account, your cloud library and your friends for good. The library on this "
                + "device stays. Type DELETE to confirm.")
        }
        .alert("Something went wrong", isPresented: Binding(get: { error != nil }, set: {
            if !$0 {
                error = nil
            }
        })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    // MARK: Signed out

    @ViewBuilder
    private var signedOut: some View {
        Section {
            ForEach(AccountProvider.allCases) { provider in
                Button { signIn(provider) } label: {
                    HStack(spacing: 12) {
                        ProviderMark(provider: provider)
                        Text("Continue with \(provider.title)")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                        Spacer()
                        if signingIn == provider {
                            ProgressView()
                        }
                    }
                }
                .disabled(signingIn != nil)
                .accessibilityIdentifier("account.signIn.\(provider.rawValue)")
            }
            Button { showingQRSignIn = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "qrcode")
                        .font(.title3)
                        .frame(width: 28)
                        .foregroundStyle(palette.primary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Sign in with another phone").foregroundStyle(.primary)
                        Text("Scan a code with a phone that's signed in").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Sign in")
        } footer: {
            Text("Your name and picture come from Google or Discord; you can change the name. Already have a library "
                + "here? It's merged with your account's, never replaced.")
        }
        .themedRows()
        if let message = account.lastError {
            Section { Text(message).foregroundStyle(.secondary) }.themedRows()
        }
    }

    private func signIn(_ provider: AccountProvider) {
        signingIn = provider
        Task {
            defer { signingIn = nil }
            do {
                try await account.signIn(provider: provider, app: app) { url in
                    try await webAuthenticationSession.authenticate(
                        using: url,
                        callbackURLScheme: AccountConfig.redirectScheme,
                        preferredBrowserSession: .shared
                    )
                }
                name = account.displayName
            } catch let failure as ASWebAuthenticationSessionError where failure.code == .canceledLogin {
                return
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    // MARK: Signed in

    @ViewBuilder
    private var signedIn: some View {
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains(SetupDebugSeed.argument) {
                SetupSyncSection()
            }
        #endif
        Section {
            VStack(spacing: 14) {
                AccountAvatar(url: account.avatarURL, name: account.displayName, size: 72)
                VStack(spacing: 4) {
                    TextField("Display name", text: $name)
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .focused($editingName)
                        .submitLabel(.done)
                        .onSubmit { Task { await account.rename(name) } }
                        .accessibilityLabel("Display name")
                    if let email = account.session?.email {
                        Text(email).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if let code = account.profile?.friendCode, !code.isEmpty {
                    FriendCodeChip(code: code)
                }
            }
            .frame(maxWidth: .infinity)
            .themedCard(padding: 18)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }

        Section {
            if account.isHeld {
                WaitlistCard(account: account)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            } else {
                SyncCard(account: account) { Task { await account.syncNow(app: app) } }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
        }

        #if DEBUG
            // The setup seed's screenshot shows this section without scrolling.
            let setupFirst = ProcessInfo.processInfo.arguments.contains(SetupDebugSeed.argument)
        #else
            let setupFirst = false
        #endif
        if !account.isHeld, !setupFirst {
            SetupSyncSection()
        }

        if !account.isHeld {
            ContinueOnSettingsSection(publisher: app.nowPlaying, center: app.continueOn)
            Section {
                NavigationLink {
                    AccountFriendsView()
                } label: {
                    HStack {
                        SettingsLabel(
                            "Friends",
                            subtitle: "Add friends, recommendations, activity",
                            systemImage: "person.2.fill",
                            color: .pink
                        )
                        Spacer()
                        let badge = account.incomingRequests + account.unseenRecommendations
                        if badge > 0 {
                            Text("\(badge)")
                                .font(.footnote.weight(.semibold).monospacedDigit())
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(palette.primary))
                                .foregroundStyle(palette.onPrimary)
                        }
                    }
                }
                Toggle(isOn: Binding(
                    get: { account.profile?.shareActivity ?? false },
                    set: { on in Task { await account.setShareActivity(on) } }
                )) {
                    SettingsLabel(
                        "Share activity",
                        subtitle: "Friends see titles you add to your library",
                        systemImage: "dot.radiowaves.left.and.right",
                        color: .orange
                    )
                }
                .disabled(account.profile == nil)
            }
            .themedRows()
        }

        Section {
            ForEach(account.devices) { device in
                DeviceRow(device: device, isThis: device.id == account.deviceID(app))
                    .swipeActions {
                        if device.id != account.deviceID(app) {
                            Button("Remove", role: .destructive) { Task { await account.removeDevice(device) } }
                        }
                    }
            }
            Button { approving = true } label: {
                SettingsLabel(
                    "Approve a sign-in",
                    subtitle: "Scan the code on a TV, computer or another phone",
                    systemImage: "qrcode.viewfinder",
                    color: .green
                )
                .foregroundStyle(.primary)
            }
        } header: {
            Text("Devices")
        } footer: {
            Text("Swipe to remove a device from this list. It stays signed in until it next talks to Yorin.")
        }
        .themedRows()

        Section {
            Button {
                exportData()
            } label: {
                HStack {
                    SettingsLabel(
                        "Export my data",
                        subtitle: "Everything in your account, as JSON",
                        systemImage: "square.and.arrow.up",
                        color: .blue
                    )
                    .foregroundStyle(.primary)
                    Spacer()
                    if exporting {
                        ProgressView()
                    }
                }
            }
            .disabled(exporting)
            Button("Sign out") { confirmingSignOut = true }
            Button("Delete account", role: .destructive) {
                deleteText = ""
                deleting = true
            }
        } footer: {
            Text("Signing out keeps your library on this device.")
        }
        .themedRows()
    }

    private func deleteAccount() {
        guard deleteText == "DELETE" else { return }
        Task {
            do {
                try await account.deleteAccount(app: app)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func exportData() {
        exporting = true
        Task {
            defer { exporting = false }
            do {
                exportFile = try await ExportFile(url: account.exportData())
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// The top of the main Settings list, as the Apple Account row in iOS Settings: the account's picture, name and when
/// it last synced when signed in; otherwise an invitation to turn it on.
struct AccountSettingsRow: View {
    @Environment(AppModel.self) private var app

    @State private var unavailable = false

    var body: some View {
        if app.account.isAvailable {
            NavigationLink(value: SettingsView.Page.account) { label(app.account) }
                .accessibilityIdentifier("settings.account.row")
        } else {
            Button { unavailable = true } label: { label(app.account) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.account.row")
                .alert("Yorin account isn't available in this build", isPresented: $unavailable) {
                    Button("OK", role: .cancel) {}
                }
        }
    }

    private func label(_ account: AccountController) -> some View {
        HStack(spacing: 14) {
            if account.isSignedIn {
                AccountAvatar(url: account.avatarURL, name: account.displayName, size: 58)
            } else {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(.white, Color.indigo.gradient)
                    .frame(width: 58, height: 58)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(account.isSignedIn ? account.displayName : "Yorin account")
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                subtitle(account)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func subtitle(_ account: AccountController) -> some View {
        if !account.isAvailable {
            Text("Not signed in")
        } else if !account.enabled {
            Text("Sync your library (beta)")
        } else if !account.isSignedIn {
            Text("Sign in to sync your library")
        } else if account.isSyncing {
            Text("Yorin account · syncing…")
        } else if account.beta == .waitlist {
            Text("Yorin account · on the waitlist")
        } else if account.lastError != nil || account.beta == .blocked {
            Text("Yorin account · sync paused")
        } else if let lastSync = account.lastSync {
            // Kept current while Settings is open.
            TimelineView(.periodic(from: .now, by: 30)) { context in
                Text("Yorin account · synced \(Self.ago(lastSync, now: context.date))")
            }
        } else {
            Text("Yorin account · not synced yet")
        }
    }

    /// "just now", "2 min ago", "3 hr ago".
    static func ago(_ date: Date, now: Date = Date()) -> String {
        if now.timeIntervalSince(date) < 60 {
            return "just now"
        }
        return date.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated).locale(.current))
    }
}

/// Settings › Friends, under the account row while signed in: a badge for unseen recommendations and incoming
/// friend requests.
struct AccountFriendsSettingsRow: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let account = app.account
        NavigationLink(value: SettingsView.Page.friends) {
            HStack {
                SettingsLabel("Friends", subtitle: detail(account), systemImage: "person.2.fill", color: .pink)
                Spacer()
                if account.badgeCount > 0 {
                    CountBadge(count: account.badgeCount)
                }
            }
        }
        .accessibilityIdentifier("settings.friends.row")
    }

    private func detail(_ account: AccountController) -> String {
        var parts: [String] = []
        if account.unseenRecommendations > 0 {
            let count = account.unseenRecommendations
            parts.append(count == 1 ? "1 new recommendation" : "\(count) new recommendations")
        }
        if account.incomingRequests > 0 {
            let count = account.incomingRequests
            parts.append(count == 1 ? "1 friend request" : "\(count) friend requests")
        }
        return parts.isEmpty ? "Recommendations and activity" : parts.joined(separator: " · ")
    }
}

/// A red count, as on iOS Settings rows and app icons.
struct CountBadge: View {
    let count: Int

    var body: some View {
        Text(count > 99 ? "99+" : "\(count)")
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .frame(minWidth: 24, minHeight: 24)
            .background(Capsule().fill(.red))
            .contentTransition(.numericText())
            .accessibilityLabel("\(count) new")
    }
}

private struct ExportFile: Identifiable {
    let url: URL

    var id: URL {
        url
    }
}

/// The system share sheet (Save to Files, AirDrop, ...).
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context _: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_: UIActivityViewController, context _: Context) {}
}

/// The closed beta: the account waits for approval. An invite code gets it in at once.
private struct WaitlistCard: View {
    let account: AccountController
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @State private var code = ""
    @State private var redeeming = false
    @State private var message: String?

    private var blocked: Bool {
        account.beta == .blocked
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: blocked ? "icloud.slash" : "hourglass")
                    .font(.system(size: 26))
                    .foregroundStyle(blocked ? Color.secondary : palette.primary)
                    .symbolEffect(.pulse, isActive: account.isSyncing)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(blocked ? "Sync isn't available for this account" : "You're on the waitlist").font(.headline)
                    Text(blocked
                        ? "Everything still works on this device."
                        :
                        "Yorin accounts are in a closed beta. Everything still works on this device; your library syncs as soon as you're in.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            if !blocked {
                HStack(spacing: 8) {
                    TextField("Invite code", text: $code)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .submitLabel(.join)
                        .onSubmit(redeem)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.tertiarySystemFill)))
                        .accessibilityIdentifier("account.invite.code")
                    Button(action: redeem) {
                        Group {
                            if redeeming {
                                ProgressView().tint(palette.onPrimary)
                            } else {
                                Text("Join").font(.body.weight(.semibold))
                            }
                        }
                        .frame(minWidth: 56, minHeight: 24)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.roundedRectangle(radius: 12))
                    .controlSize(.large)
                    .disabled(redeeming || code.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
                Button("Check again") { Task { await account.syncNow(app: app) } }
                    .font(.footnote)
                    .disabled(account.isSyncing)
            }
        }
        .themedCard(padding: 18)
    }

    private func redeem() {
        guard !redeeming else { return }
        redeeming = true
        message = nil
        Task {
            do {
                let result = try await account.redeemInvite(code: code, app: app)
                message = result.message
                if result == .approved {
                    code = ""
                }
            } catch {
                message = error.localizedDescription
            }
            redeeming = false
        }
    }
}

/// Sync status, counts and Sync now.
private struct SyncCard: View {
    let account: AccountController
    let syncNow: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: account.lastError == nil ? "checkmark.icloud.fill" : "exclamationmark.icloud.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(account.lastError == nil ? palette.primary : .orange)
                    .symbolEffect(.pulse, isActive: account.isSyncing)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            if let counts = account.counts {
                HStack(spacing: 0) {
                    stat(counts.library, "in library")
                    Divider().frame(height: 28)
                    stat(counts.progress, "read & watched")
                    Divider().frame(height: 28)
                    stat(counts.categories, "categories")
                }
            }
            Button(action: syncNow) {
                Group {
                    if account.isSyncing {
                        ProgressView().tint(palette.onPrimary)
                    } else {
                        Text("Sync now").font(.body.weight(.semibold))
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 24)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.roundedRectangle(radius: 12))
            .controlSize(.large)
            .disabled(account.isSyncing)
        }
        .themedCard(padding: 18)
    }

    private func stat(_ value: Int, _ label: String) -> some View {
        VStack(spacing: 1) {
            Text(value.formatted()).font(.headline.monospacedDigit())
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var title: String {
        if account.isSyncing {
            return "Syncing…"
        }
        return account.lastSync.map { "Synced \($0.formatted(.relative(presentation: .named)))" } ?? "Not synced yet"
    }

    private var subtitle: String {
        if let error = account.lastError {
            return error
        }
        guard let summary = account.lastSummary else { return "Library, progress and categories" }
        let changes = summary.applied.total
        var parts =
            [changes == 0 ? "Up to date" : "\(changes) change\(changes == 1 ? "" : "s") from your other devices"]
        if summary.applied.added > 0 {
            parts.append("\(summary.applied.added) new title\(summary.applied.added == 1 ? "" : "s")")
        }
        return parts.joined(separator: " · ")
    }
}

private struct DeviceRow: View {
    let device: AccountDevice
    let isThis: Bool
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette

    var body: some View {
        let platform = AccountPlatform(rawValue: device.platform)
        HStack(spacing: 12) {
            SettingsIcon(systemImage: platform?.systemImage ?? "questionmark.square", color: .gray)
            VStack(alignment: .leading, spacing: 1) {
                Text(device.name.isEmpty ? (platform?.title ?? "Device") : device.name)
                Text(detail).font(.caption).foregroundStyle(.secondary)
                if let status {
                    Text(status).font(.caption).foregroundStyle(palette.readableAccent(on: palette.background))
                }
            }
            Spacer()
            if isThis {
                Text("This device").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            }
        }
    }

    /// Continue on: "Sharing" for this device, "Watching now · Frieren S1 E4" for another one that is playing.
    private var status: String? {
        if isThis {
            return app.nowPlaying.enabled ? "Sharing" : "Not sharing"
        }
        return app.continueOn.playingNow(deviceID: device.id)
    }

    private var detail: String {
        var parts = [AccountPlatform(rawValue: device.platform)?.title ?? device.platform]
        if !device.appVersion.isEmpty {
            parts.append("v\(device.appVersion)")
        }
        if let seen = device.lastSeen, !isThis {
            parts.append(seen.formatted(.relative(presentation: .named)))
        }
        return parts.joined(separator: " · ")
    }
}

/// The friend code with a copy button.
struct FriendCodeChip: View {
    let code: String
    @State private var copied = false
    @Environment(\.palette) private var palette

    var body: some View {
        Button {
            UIPasteboard.general.string = code
            Haptics.play(.success)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                copied = false
            }
        } label: {
            HStack(spacing: 8) {
                Text("Friend code").font(.caption).foregroundStyle(.secondary)
                Text(code).font(.callout.monospaced().weight(.semibold)).foregroundStyle(.primary)
                Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.caption).foregroundStyle(palette.primary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(palette.primary.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Friend code \(code.map(String.init).joined(separator: " ")). Copy")
    }
}

/// A round profile picture, or the initial.
struct AccountAvatar: View {
    let url: URL?
    let name: String
    var size: CGFloat = 40
    @Environment(\.palette) private var palette

    var body: some View {
        AsyncImage(url: url) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            ZStack {
                palette.primary.opacity(0.18)
                Text(String(name.prefix(1)).uppercased())
                    .font(.system(size: size * 0.42, weight: .semibold, design: .rounded))
                    .foregroundStyle(palette.primary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

/// A small brand-neutral mark for each provider.
private struct ProviderMark: View {
    let provider: AccountProvider

    var body: some View {
        Text(provider == .google ? "G" : "D")
            .font(.system(size: 15, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(provider == .google ? Color(red: 0.26, green: 0.52, blue: 0.96) : Color(
                        red: 0.35,
                        green: 0.40,
                        blue: 0.95
                    ))
            )
            .accessibilityHidden(true)
    }
}
