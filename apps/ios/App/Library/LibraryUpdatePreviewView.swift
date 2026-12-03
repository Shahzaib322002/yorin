import MangaCore
import MangaData
import SwiftUI

/// "What gets updated": the series a full library update checks, and the skipped ones grouped
/// by reason, each reason with the setting behind it. Series can be set to never or always
/// update from here.
struct LibraryUpdatePreviewView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case willUpdate, skipped

        var id: Self {
            self
        }

        var title: String {
            switch self {
            case .willUpdate: "Will update"
            case .skipped: "Skipped"
            }
        }
    }

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.navigate) private var navigate
    @State private var preview: LibraryUpdatePreview?
    @State private var filter: Filter = .willUpdate
    @State private var query = ""

    var body: some View {
        let settings = LibraryUpdateSettings.shared
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text(preview?.summary ?? "Checking your library…")
                        .font(.subheadline.weight(.semibold))
                        .accessibilityIdentifier("update-preview-summary")
                    Picker("Show", selection: $filter) {
                        ForEach(Filter.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                .padding(.vertical, 4)
            }
            .themedRows()
            if let preview {
                content(preview.matching(query))
            }
        }
        .listStyle(.insetGrouped)
        .readableContentWidth()
        .themedBackground()
        .navigationTitle("What gets updated")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search series")
        .safeAreaInset(edge: .bottom, spacing: 0) { updateButton }
        .overlay {
            if preview == nil {
                ProgressView()
            }
        }
        .task(id: [preferences.libraryUpdateRestrictions, settings.includedCategories, settings.excludedCategories]) {
            await load()
        }
        .onChange(of: app.updater.isRunning) { _, running in
            if !running {
                Task { await load() }
            }
        }
    }

    @ViewBuilder
    private func content(_ shown: LibraryUpdatePreview) -> some View {
        switch filter {
        case .willUpdate:
            Section {
                ForEach(shown.willUpdate) { row($0) }
            } footer: {
                if shown.willUpdate.isEmpty {
                    Text(query.isEmpty ? "A library update would check nothing." : "No matches.")
                }
            }
            .themedRows()
        case .skipped:
            if shown.skipped.isEmpty {
                Section {} footer: {
                    Text(query.isEmpty ? "Nothing is skipped." : "No matches.")
                }
            }
            ForEach(shown.skipped) { group in
                Section {
                    explanation(group.reason)
                    ForEach(group.entries) { row($0) }
                } header: {
                    Text("\(group.reason.title) · \(group.entries.count)")
                }
                .themedRows()
            }
        }
    }

    @ViewBuilder
    private func explanation(_ reason: LibraryUpdateSkipReason) -> some View {
        Text(reason.explanation)
            .font(.footnote)
            .foregroundStyle(.secondary)
        if let setting = reason.settingsRoute {
            NavigationLink(value: setting.route) {
                Label(setting.title, systemImage: "gearshape")
                    .font(.subheadline)
            }
        }
    }

    private func row(_ entry: LibraryUpdatePreview.Entry) -> some View {
        NavigationLink(value: Route.manga(id: entry.id)) {
            LibraryUpdatePreviewRow(entry: entry, referer: app.referer(sourceID: entry.item.manga.source))
        }
        .swipeActions(edge: .trailing) { strategyButton(entry) }
        .contextMenu {
            Button("Open series", systemImage: "book") { navigate(.manga(id: entry.id)) }
            strategyButton(entry)
        }
    }

    @ViewBuilder
    private func strategyButton(_ entry: LibraryUpdatePreview.Entry) -> some View {
        if entry.neverUpdates {
            Button("Always update", systemImage: "arrow.clockwise") {
                Task { await setNeverUpdates(entry, false) }
            }
            .tint(.blue)
        } else {
            Button("Never update this", systemImage: "nosign") {
                Task { await setNeverUpdates(entry, true) }
            }
            .tint(.orange)
        }
    }

    private var updateButton: some View {
        Button {
            Haptics.play(.press)
            Task { await LibraryUpdater.requestNotificationPermission() }
            app.updater.start(app: app, preferences: preferences)
        } label: {
            Group {
                if let progress = app.updater.progress {
                    Text("Updating \(progress.done) of \(progress.total)…")
                } else {
                    Text("Update these now")
                }
            }
            .font(.headline)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(app.updater.isRunning || (preview?.willUpdate.isEmpty ?? true))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }

    // MARK: Data

    private func load() async {
        let database = app.database
        async let libraryRows = (try? database.library()) ?? []
        async let trackRows = (try? database.libraryTracks()) ?? [:]
        async let categoryRows = (try? database.categories()) ?? []
        let (library, tracks, categories) = await (libraryRows, trackRows, categoryRows)
        var names: [Int64: String] = [:]
        for id in Set(library.map(\.manga.source)) {
            names[id] = await app.sourceName(id: id)
        }
        let rules = LibraryUpdateSettings.shared.rules(
            restrictions: preferences.libraryUpdateRestrictions,
            categoryID: nil,
            categories: categories
        )
        let built = await Task.detached(priority: .userInitiated) {
            LibraryUpdatePreview.build(library, rules: rules, tracks: tracks, sourceNames: names)
        }.value
        guard !Task.isCancelled else { return }
        if preview != built {
            preview = built
        }
    }

    private func setNeverUpdates(_ entry: LibraryUpdatePreview.Entry, _ never: Bool) async {
        Haptics.play(.press)
        var manga = entry.item.manga
        manga.updateStrategy = (never ? UpdateStrategy.onlyFetchOnce : .alwaysUpdate).rawValue
        _ = try? await app.database.save(manga)
        await load()
    }
}

/// A series in the update preview: cover, title, source, and its source and tracker statuses.
struct LibraryUpdatePreviewRow: View {
    let entry: LibraryUpdatePreview.Entry
    let referer: String?

    var body: some View {
        HStack(spacing: 12) {
            CoverImage(url: entry.item.manga.coverURL, referer: referer, cornerRadius: 5)
                .frame(width: 40)
                .coverFrame(cornerRadius: 5)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.item.manga.displayTitle)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                if !entry.sourceName.isEmpty {
                    Text(entry.sourceName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if hasChips {
                    HStack(spacing: 6) {
                        if let status = entry.sourceStatus {
                            StatusChip(title: status.title, systemImage: status.systemImage, color: .secondary)
                        }
                        if let track = entry.trackStatus {
                            StatusChip(title: track.title, systemImage: track.systemImage, color: track.color)
                        }
                        if entry.neverUpdates {
                            StatusChip(title: "Never updates", systemImage: "nosign", color: .orange)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var hasChips: Bool {
        entry.sourceStatus != nil || entry.trackStatus != nil || entry.neverUpdates
    }
}

private struct StatusChip: View {
    let title: String
    let systemImage: String
    let color: Color

    var body: some View {
        Label(title, systemImage: systemImage)
            .labelStyle(.titleAndIcon)
            .font(.caption2.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
    }
}

/// The library update menu for the Library and Recents toolbars: update now, see what an update
/// would check, or what is likely out this week. The library's adds Surprise me and smart categories.
struct LibraryUpdateMenu: View {
    var libraryExtras = false

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.navigate) private var navigate

    var body: some View {
        Menu {
            Button("Update library", systemImage: "arrow.clockwise") {
                Task { await LibraryUpdater.requestNotificationPermission() }
                app.updater.start(app: app, preferences: preferences)
            }
            .disabled(app.updater.isRunning)
            Button("What gets updated", systemImage: "list.bullet.rectangle") {
                navigate(.libraryUpdatePreview)
            }
            Button("Upcoming", systemImage: "calendar") {
                navigate(.upcoming)
            }
            if libraryExtras {
                Section {
                    Button("Surprise me", systemImage: "dice") {
                        navigate(.surpriseMe)
                    }
                    Button("Smart categories", systemImage: "sparkles") {
                        navigate(.smartCategories)
                    }
                    Button("Track your library", systemImage: "link.badge.plus") {
                        navigate(.trackLibrary(nil))
                    }
                    Button("Binge queue", systemImage: "text.line.first.and.arrowtriangle.forward") {
                        navigate(.bingeQueue)
                    }
                    Button("Top lists", systemImage: "list.number") {
                        navigate(.topLists)
                    }
                }
            }
        } label: {
            Image(systemName: "arrow.triangle.2.circlepath")
        }
        .accessibilityLabel("Library update")
        .accessibilityIdentifier("library-update-menu")
    }
}
