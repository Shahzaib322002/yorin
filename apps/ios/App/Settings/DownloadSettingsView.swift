import MangaData
import SwiftUI

/// J2K's Downloads settings: rolling downloads (ahead and behind as one switch), storage used,
/// new chapters (with its category picker), download ahead while reading, and deleting after
/// reading.
struct DownloadSettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @State private var categories: [CategoryRecord] = []

    var body: some View {
        @Bindable var preferences = preferences
        @Bindable var options = DownloadOptions.shared
        Form {
            Section {
                NavigationLink {
                    DownloadsView()
                } label: {
                    SettingsLabel("Download manager", systemImage: "tray.and.arrow.down.fill", color: .blue)
                }
            }
            .themedRows()
            RollingDownloadsSection()
            DownloadStorageSection()
            Section {
                Toggle("Download new chapters", isOn: $preferences.downloadNewChapters)
                if preferences.downloadNewChapters {
                    NavigationLink {
                        AutoDownloadCategoriesView(categories: categories)
                    } label: {
                        LabeledContent("Categories", value: categorySummary)
                    }
                    Toggle("Only on Wi-Fi", isOn: $options.newChaptersOnlyOnWiFi)
                }
            } header: {
                Text("New chapters")
            } footer: {
                Text("After a library update, new chapters of library manga in these categories download.")
            }
            .themedRows()
            Section {
                Picker("Download ahead", selection: $options.downloadAhead) {
                    Text("Off").tag(0)
                    ForEach(1 ... 3, id: \.self) { count in
                        Text("Next \(count) unread chapter\(count == 1 ? "" : "s")").tag(count)
                    }
                }
                if options.downloadAhead > 0 {
                    Toggle("Only on Wi-Fi", isOn: $options.downloadAheadOnlyOnWiFi)
                }
            } header: {
                Text("While reading")
            } footer: {
                Text("Reading a manga in your library downloads its next unread chapters in the background.")
            }
            .themedRows()
            QueueDownloadsSection()
            Section {
                Toggle("When marked as read", isOn: $preferences.removeAfterMarkedAsRead)
                Picker("After reading", selection: $preferences.removeAfterReadSlots) {
                    Text("Disabled").tag(-1)
                    Text("Last read chapter").tag(0)
                    Text("Second to last chapter").tag(1)
                    Text("Third to last chapter").tag(2)
                    Text("Fourth to last chapter").tag(3)
                    Text("Fifth to last chapter").tag(4)
                }
                Picker("Days after reading", selection: $options.deleteAfterDays) {
                    ForEach(DownloadCleanup.dayChoices, id: \.self) { days in
                        Text(DownloadCleanup.title(days: days)).tag(days)
                    }
                }
                if options.deleteAfterDays > 0 {
                    Toggle("Keep bookmarked chapters", isOn: $options.cleanupKeepsBookmarked)
                }
            } header: {
                Text("Delete chapters")
            } footer: {
                if options.deleteAfterDays > 0 {
                    Text("Read chapters are deleted once it's been this long since you read them. "
                        + "Checked when the app opens.")
                }
            }
            .themedRows()
        }
        .navigationTitle("Downloads")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
        .task { categories = await (try? app.database.categories()) ?? [] }
    }

    private var categorySummary: String {
        AutoDownloadCategoriesView.summary(
            included: DownloadOptions.shared.newChapterCategories,
            excluded: DownloadOptions.shared.newChapterExcluded,
            categories: categories
        )
    }
}

/// J2K's include / exclude category picker for new chapter downloads: tap to include, tap again
/// to exclude, again to clear. With nothing included, every category is.
struct AutoDownloadCategoriesView: View {
    let categories: [CategoryRecord]

    var body: some View {
        @Bindable var options = DownloadOptions.shared
        Form {
            Section {
                ForEach(Self.choices(categories), id: \.id) { choice in
                    Button {
                        Self.cycle(
                            choice.id,
                            included: &options.newChapterCategories,
                            excluded: &options.newChapterExcluded
                        )
                    } label: {
                        HStack {
                            Text(choice.name).foregroundStyle(.primary)
                            Spacer()
                            stateIcon(for: choice.id, options: options)
                        }
                    }
                }
            } footer: {
                Text("Included categories download new chapters; excluded ones never do, even when a manga is "
                    + "also in an included category. Include none to download for all categories.")
            }
            .themedRows()
        }
        .navigationTitle("Categories")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
    }

    @ViewBuilder
    private func stateIcon(for id: String, options: DownloadOptions) -> some View {
        if options.newChapterExcluded.contains(id) {
            Image(systemName: "minus.circle.fill").foregroundStyle(.red).accessibilityLabel("Excluded")
        } else if options.newChapterCategories.contains(id) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint).accessibilityLabel("Included")
        } else {
            Image(systemName: "circle").foregroundStyle(.secondary).accessibilityLabel("Not chosen")
        }
    }

    /// The default category, then the user's, as IDs and names.
    static func choices(_ categories: [CategoryRecord]) -> [(id: String, name: String)] {
        [(String(CategoryRecord.defaultID), "Default")] + categories
            .filter { $0.id != CategoryRecord.defaultID }
            .compactMap { category in category.id.map { (String($0), category.name) } }
    }

    /// Not chosen → included → excluded → not chosen.
    static func cycle(_ id: String, included: inout Set<String>, excluded: inout Set<String>) {
        if included.contains(id) {
            included.remove(id)
            excluded.insert(id)
        } else if excluded.contains(id) {
            excluded.remove(id)
        } else {
            included.insert(id)
        }
    }

    static func summary(included: Set<String>, excluded: Set<String>, categories: [CategoryRecord]) -> String {
        let names = Dictionary(choices(categories).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let include = included.compactMap { names[$0] }.sorted()
        let exclude = excluded.compactMap { names[$0] }.sorted()
        var parts = [include.isEmpty ? "All" : include.joined(separator: ", ")]
        if !exclude.isEmpty {
            parts.append("not " + exclude.joined(separator: ", "))
        }
        return parts.joined(separator: "; ")
    }
}
