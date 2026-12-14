import SwiftUI
import UIKit
import UserNotifications

// MARK: - Sources

/// No source list is built in: the user pastes the address of an extension repository or source
/// list, on the same Source lists page as in Settings.
struct SourcesStep: View {
    @Environment(AppPreferences.self) private var preferences
    @State private var lists = AidokuSourceLists.shared
    @State private var addingList = false

    private var listCount: Int {
        lists.urls.count + preferences.extensionRepositories.count
    }

    var body: some View {
        OnboardingPage(
            systemImage: "safari.fill",
            title: "Add sources",
            message: "Sources are the sites \(Brand.name) reads manga from, and source lists say where to find them."
        ) {
            VStack(spacing: 12) {
                OnboardingChoice(
                    title: listCount == 0 ? "Add a repository" : "Source lists",
                    detail: listCount == 0
                        ? "No extension repositories yet. Add one by pasting its URL."
                        : "\(listCount) added",
                    systemImage: "plus.circle.fill",
                    color: .indigo,
                    accessory: .chevron
                ) {
                    addingList = true
                }
                if listCount == 0 {
                    FindRepositoriesButton()
                }
            }
            OnboardingFootnote(
                text: "Install the sources you want from Browse → Sources. Lists can also be added later in "
                    + "Settings → Sources."
            )
        }
        .sheet(isPresented: $addingList) {
            NavigationStack {
                SettingsSourcesPage(jump: .manga)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { addingList = false }
                        }
                    }
            }
        }
    }
}

// MARK: - Library

/// Restore a `.tachibk` backup through the Backup and restore page, or start with an empty
/// library.
struct LibraryStep: View {
    let startFresh: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @State private var restoring = false
    @State private var libraryCount = 0

    var body: some View {
        OnboardingPage(
            systemImage: "books.vertical.fill",
            title: "Bring your library",
            message: "Coming from Tachiyomi, Mihon or TachiyomiJ2K? Restore a backup and pick up where you left off."
        ) {
            VStack(spacing: 12) {
                OnboardingChoice(
                    title: libraryCount > 0 ? "Backup restored" : "Restore a backup",
                    detail: libraryCount > 0
                        ? "\(libraryCount) manga in your library"
                        : "A .tachibk file from Tachiyomi, Mihon or J2K",
                    systemImage: "externaldrive.fill.badge.timemachine",
                    color: .purple,
                    accessory: libraryCount > 0 ? .checked : .chevron
                ) {
                    restoring = true
                }
                OnboardingChoice(
                    title: "Start fresh",
                    detail: "Find something new to read in Browse",
                    systemImage: "sparkles",
                    color: .pink,
                    action: startFresh
                )
            }
            OnboardingFootnote(text: "Backups bring your categories, reading history and tracking along too.")
        }
        .sheet(isPresented: $restoring, onDismiss: reloadCount) {
            NavigationStack {
                BackupSettingsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { restoring = false }
                        }
                    }
            }
            .tint(palette.primary)
        }
        .task { await countLibrary() }
    }

    private func reloadCount() {
        Task { await countLibrary() }
    }

    private func countLibrary() async {
        libraryCount = await (try? app.database.library().count) ?? 0
    }
}

// MARK: - Updates

/// Notifications for new chapters and episodes, and how often the library checks for them, both the
/// existing settings.
struct UpdatesStep: View {
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var status: UNAuthorizationStatus = .notDetermined
    @State private var asking = false

    var body: some View {
        @Bindable var preferences = preferences
        OnboardingPage(
            systemImage: "bell.badge.fill",
            title: "Stay up to date",
            message: "\(Brand.name) can check your library for new chapters and episodes and let you know when they arrive."
        ) {
            VStack(spacing: 12) {
                OnboardingChoice(
                    title: notificationTitle,
                    detail: notificationDetail,
                    systemImage: "bell.fill",
                    color: .red,
                    accessory: notificationAccessory,
                    action: notificationAction
                )
                HStack(spacing: 14) {
                    SettingsIcon(systemImage: "arrow.triangle.2.circlepath", color: .green, size: 40)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Auto updates").font(.headline)
                        Text("Runs in the background when iOS allows").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Picker("Check for new chapters and episodes", selection: $preferences.libraryUpdateInterval) {
                        ForEach(LibrarySettingsView.intervals, id: \.self) { hours in
                            Text(LibrarySettingsView.intervalTitle(hours)).tag(hours)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                .themedCard(padding: 16, cornerRadius: 18)
                .onChange(of: preferences.libraryUpdateInterval) { _, hours in
                    LibraryUpdater.scheduleBackgroundUpdate(intervalHours: hours)
                }
            }
            OnboardingFootnote(text: "Library updates can be fine-tuned in Settings → Library.")
        }
        .task { await refreshStatus() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await refreshStatus() }
            }
        }
    }

    private var notificationTitle: String {
        switch status {
        case .authorized, .provisional, .ephemeral: "Notifications on"
        case .denied: "Notifications off"
        default: "Allow notifications"
        }
    }

    private var notificationDetail: String {
        switch status {
        case .authorized, .provisional, .ephemeral: "You'll hear about new chapters and episodes"
        case .denied: "Turn them on in the Settings app"
        default: "Get an alert when new chapters or episodes are found"
        }
    }

    private var notificationAccessory: OnboardingChoice.Accessory {
        if asking {
            return .working
        }
        switch status {
        case .authorized, .provisional, .ephemeral: return .checked
        case .denied: return .chevron
        default: return .unchecked
        }
    }

    private func notificationAction() {
        switch status {
        case .notDetermined:
            Task {
                asking = true
                await LibraryUpdater.requestNotificationPermission()
                await refreshStatus()
                asking = false
            }
        case .denied:
            if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                openURL(url)
            }
        default:
            break
        }
    }

    private func refreshStatus() async {
        status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
}
