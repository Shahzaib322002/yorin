import MangaData
import MangaSync
import SwiftUI

/// Settings → Sync: a shared folder (iCloud Drive works, no Apple developer account needed)
/// that every device writes its own file to and reads the others' from, plus Spotlight and
/// Handoff.
struct SyncSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var choosingFolder = false
    @State private var confirmingStop = false

    var body: some View {
        @Bindable var sync = app.sync
        Form {
            Section {
                SyncHero(sync: sync, chooseFolder: { choosingFolder = true }, syncNow: syncNow)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }

            if sync.isConfigured {
                Section {
                    Button { choosingFolder = true } label: {
                        AdaptiveStack {
                            SettingsLabel(
                                "Sync folder",
                                subtitle: sync.folderName,
                                systemImage: "folder.fill",
                                color: .blue
                            )
                            .foregroundStyle(.primary)
                            Spacer()
                            Text("Change").foregroundStyle(.secondary)
                        }
                    }
                    Picker(selection: $sync.frequency) {
                        ForEach(SyncFrequency.allCases) { Text($0.title).tag($0) }
                    } label: {
                        SettingsLabel(
                            "Sync",
                            subtitle: sync.frequency.explanation,
                            systemImage: "arrow.triangle.2.circlepath",
                            color: .green
                        )
                    }
                    if sync.frequency == .daily {
                        LabeledContent("Next automatic sync", value: nextSyncText(sync))
                            .font(.subheadline)
                    }
                } footer: {
                    Text(
                        "Other devices pick up changes once the folder's files reach them. In iCloud Drive that "
                            + "usually takes seconds to a few minutes."
                    )
                }
                .themedRows()

                devicesSection(sync)
                statusSection(sync)
            }

            Section {
                HStack {
                    SettingsLabel("Device name", systemImage: deviceSymbol, color: .gray)
                    TextField(UIDevice.current.model, text: $sync.deviceName)
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(.secondary)
                        .submitLabel(.done)
                }
            } header: {
                Text("This device")
            } footer: {
                Text(
                    "How this device shows on your others. The two builds on one device sync as two devices."
                )
            }
            .themedRows()

            Section {
                Toggle(isOn: $sync.spotlightEnabled) {
                    SettingsLabel(
                        "Spotlight",
                        subtitle: "Find library manga from Home Screen search",
                        systemImage: "magnifyingglass",
                        color: .gray
                    )
                }
                Toggle(isOn: $sync.handoffEnabled) {
                    SettingsLabel(
                        "Handoff",
                        subtitle: "Continue the manga or chapter on another device",
                        systemImage: "macbook.and.iphone",
                        color: .blue
                    )
                }
            } header: {
                Text("Continuity")
            } footer: {
                Text(
                    "Handoff works between devices signed in with the same Apple ID and with Handoff on "
                        + "in iOS Settings."
                )
            }
            .themedRows()

            Section {
                SyncedThings()
            } header: {
                Text("What syncs")
            }
            .themedRows()

            if sync.isConfigured {
                Section {
                    Button("Stop syncing", role: .destructive) { confirmingStop = true }
                } footer: {
                    Text("Your library stays on this device and the folder keeps the other devices' files.")
                }
                .themedRows()
            }
        }
        .navigationTitle("Sync")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { outcome in
            if case let .success(url) = outcome {
                app.sync.setFolder(url)
                syncNow()
            }
        }
        .confirmationDialog("Stop syncing this device?", isPresented: $confirmingStop, titleVisibility: .visible) {
            Button("Stop syncing", role: .destructive) { app.sync.setFolder(nil) }
        }
    }

    private var deviceSymbol: String {
        UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
    }

    /// "13 Nov 2026 at 18:04", or when the app next opens if a sync is already due. The sync
    /// itself waits for the app to open or close, or for a background wake-up.
    private func nextSyncText(_ sync: SyncController) -> String {
        guard let next = sync.nextAutomaticSync else { return "Next time the app opens" }
        return next.formatted(date: .abbreviated, time: .shortened)
    }

    private func syncNow() {
        Task {
            await app.sync.syncNow(app: app)
            Haptics.play(app.sync.lastError == nil ? .success : .failure)
        }
    }

    private func devicesSection(_ sync: SyncController) -> some View {
        Section {
            if sync.peers.isEmpty {
                Text(sync.lastSync == nil ? "Sync once to see your other devices." : "No other devices yet.")
                    .foregroundStyle(.secondary)
            }
            ForEach(sync.peers) { peer in
                PeerRow(peer: peer)
                    .swipeActions {
                        Button("Forget", role: .destructive) { sync.forget(peer) }
                    }
            }
        } header: {
            Text("Other devices")
        } footer: {
            if !sync.peers.isEmpty {
                Text("Swipe to forget a device you no longer use. What it synced stays.")
            }
        }
        .themedRows()
    }

    @ViewBuilder
    private func statusSection(_ sync: SyncController) -> some View {
        if !sync.pending.isEmpty || !sync.problems.isEmpty || sync.lastError != nil {
            Section {
                if !sync.pending.isEmpty {
                    Label(
                        "\(sync.pending.count) device file\(sync.pending.count == 1 ? " is" : "s are") still "
                            + "downloading from iCloud. They're read on the next sync.",
                        systemImage: "icloud.and.arrow.down"
                    )
                    .foregroundStyle(.secondary)
                }
                ForEach(sync.problems, id: \.self) { problem in
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                if let error = sync.lastError {
                    Label(error, systemImage: "xmark.octagon").foregroundStyle(.red)
                }
            }
            .font(.footnote)
            .themedRows()
        }
    }
}

/// The top of the page: how the last sync went and the main action.
private struct SyncHero: View {
    let sync: SyncController
    let chooseFolder: () -> Void
    let syncNow: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: sync.isConfigured ? "arrow.triangle.2.circlepath.icloud.fill" : "icloud.slash.fill")
                .font(.system(size: 34))
                .foregroundStyle(palette.primary)
                .symbolEffect(.pulse, isActive: sync.isSyncing)
                .accessibilityHidden(true)
            VStack(spacing: 3) {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Button(action: sync.isConfigured ? syncNow : chooseFolder) {
                Group {
                    if sync.isSyncing {
                        ProgressView().tint(palette.onPrimary)
                    } else {
                        Text(sync.isConfigured ? "Sync now" : "Choose sync folder").font(.body.weight(.semibold))
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 24)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.roundedRectangle(radius: 12))
            .controlSize(.large)
            .disabled(sync.isSyncing)
        }
        .themedCard(padding: 18)
    }

    private var title: String {
        guard sync.isConfigured else { return "Sync is off" }
        if sync.isSyncing {
            return "Syncing…"
        }
        return sync.lastSync.map { "Synced \($0.formatted(.relative(presentation: .named)))" } ?? "Not synced yet"
    }

    private var subtitle: String {
        guard let folder = sync.folderName else {
            return "Pick a folder in iCloud Drive (or any shared folder) to keep your library, reading progress "
                + "and categories the same on all your devices."
        }
        var parts = ["In \(folder)"]
        let devices = sync.peers.count
        if devices > 0 {
            parts.append("with \(devices) other device\(devices == 1 ? "" : "s")")
        }
        if let report = sync.lastReport, sync.lastSync != nil {
            let total = report.total + sync.lastExtrasChanged + sync.lastMediaChanged
            parts.append(total == 0 ? "up to date" : "\(total) change\(total == 1 ? "" : "s")")
        }
        return parts.joined(separator: " · ")
    }
}

/// Another device in the folder.
private struct PeerRow: View {
    let peer: SyncPeer

    var body: some View {
        HStack(spacing: 14) {
            SettingsIcon(
                systemImage: peer.device.model.lowercased().contains("ipad") ? "ipad" : "iphone",
                color: peer.device.brand == "Tachiyomi" ? .indigo : .pink
            )
            AdaptiveStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(peer.device.name)
                    Text("\(peer.device.brand) · \(peer.libraryCount) in library")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Text(Date(timeIntervalSince1970: Double(peer.writtenAt) / 1000)
                    .formatted(.relative(presentation: .named)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// What travels between devices, and what does not.
private struct SyncedThings: View {
    private static let synced: [(String, String)] = [
        ("books.vertical.fill", "Library, categories, their order and sort, and date added"),
        ("checkmark.circle.fill", "Read, bookmarked and last page per chapter"),
        ("clock.fill", "History and reading time"),
        ("arrow.triangle.2.circlepath", "Tracker entries (logins stay on each device)"),
        ("slider.horizontal.3", "Per-series reader and chapter list settings"),
        ("pencil", "Edited titles and details"),
        ("photo.fill", "Custom covers"),
        ("gearshape.fill", "Theme, reader, library, browse and update settings"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Self.synced, id: \.1) { symbol, text in
                Label(text, systemImage: symbol)
            }
            Label(
                "Stay on each device: downloads, backup and download folders, brightness, filters, security",
                systemImage: "minus.circle"
            )
            .foregroundStyle(.secondary)
        }
        .font(.subheadline)
        .padding(.vertical, 4)
    }
}
