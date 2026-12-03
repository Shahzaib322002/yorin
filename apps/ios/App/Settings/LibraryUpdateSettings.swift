import Foundation
import MangaData
import Observation
import SwiftUI

/// Library update settings kept apart from `AppPreferences`: J2K's "categories to include /
/// exclude in global update". These sync (see `SyncedSettings`), so categories are stored by
/// name, not by row ID (which differs between devices); the default category is
/// `defaultCategoryKey`.
@MainActor
@Observable
final class LibraryUpdateSettings {
    static let shared = LibraryUpdateSettings()

    enum Keys {
        static let includedCategories = "library_update_category_names"
        static let excludedCategories = "library_update_category_names_exclude"
        /// Device-only: the tracker restriction was added for users who skip completed series.
        static let trackerRestrictionAdded = "library_update_tracker_restriction_added"
    }

    /// The default category ("no categories"); a real category cannot have an empty name.
    nonisolated static let defaultCategoryKey = ""

    @ObservationIgnored private let defaults: UserDefaults

    /// With any included, a full library update only checks series in them.
    var includedCategories: Set<String> {
        didSet { defaults.set(includedCategories.sorted(), forKey: Keys.includedCategories) }
    }

    /// Series in these are never checked by a full library update, winning over inclusions.
    var excludedCategories: Set<String> {
        didSet { defaults.set(excludedCategories.sorted(), forKey: Keys.excludedCategories) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        includedCategories = Set(defaults.stringArray(forKey: Keys.includedCategories) ?? [])
        excludedCategories = Set(defaults.stringArray(forKey: Keys.excludedCategories) ?? [])
    }

    /// Picks up values another device synced into the defaults.
    func reload() {
        let fresh = LibraryUpdateSettings(defaults: defaults)
        if includedCategories != fresh.includedCategories {
            includedCategories = fresh.includedCategories
        }
        if excludedCategories != fresh.excludedCategories {
            excludedCategories = fresh.excludedCategories
        }
    }

    /// Keeps a renamed category's choice.
    func renameCategory(from old: String, to new: String) {
        guard old != new else { return }
        if includedCategories.remove(old) != nil {
            includedCategories.insert(new)
        }
        if excludedCategories.remove(old) != nil {
            excludedCategories.insert(new)
        }
    }

    /// Category keys (names, or the default key) as this device's row IDs; names no category
    /// has any more drop out, so a deleted included category does not stop every update.
    nonisolated static func resolve(_ keys: Set<String>, categories: [CategoryRecord]) -> Set<Int64> {
        var ids: Set<Int64> = []
        for key in keys {
            if key == defaultCategoryKey {
                ids.insert(CategoryRecord.defaultID)
            } else if let id = categories.first(where: { $0.name == key })?.id {
                ids.insert(id)
            }
        }
        return ids
    }

    /// The rules a library update runs by. Updating one category ignores include and exclude.
    func rules(restrictions: Set<String>, categoryID: Int64?, categories: [CategoryRecord]) -> LibraryUpdateRules {
        var rules = LibraryUpdateRules(restrictions: restrictions, categoryID: categoryID)
        if categoryID == nil {
            rules.includedCategories = Self.resolve(includedCategories, categories: categories)
            rules.excludedCategories = Self.resolve(excludedCategories, categories: categories)
        }
        return rules
    }

    /// As `rules(restrictions:categoryID:categories:)`, reading the categories only when needed.
    func rules(restrictions: Set<String>, categoryID: Int64?, database: AppDatabase) async -> LibraryUpdateRules {
        let needsCategories = categoryID == nil && !(includedCategories.isEmpty && excludedCategories.isEmpty)
        let categories = needsCategories ? await (try? database.categories()) ?? [] : []
        return rules(restrictions: restrictions, categoryID: categoryID, categories: categories)
    }

    /// The categories row's value: "All", or the included ones and the excluded ones.
    static func summary(included: Set<String>, excluded: Set<String>) -> String {
        func names(_ keys: Set<String>) -> String {
            keys.map { $0 == defaultCategoryKey ? "Default" : $0 }.sorted().joined(separator: ", ")
        }
        var parts = [included.isEmpty ? "All" : names(included)]
        if !excluded.isEmpty {
            parts.append("not " + names(excluded))
        }
        return parts.joined(separator: "; ")
    }
}

extension AppPreferences {
    /// Turns on "skip completed or dropped on a tracker" once, for everyone who skips completed
    /// series (fresh installs get every restriction anyway). Later choices stick.
    func addTrackerRestrictionOnce() {
        let key = LibraryUpdateSettings.Keys.trackerRestrictionAdded
        guard !defaults.bool(forKey: key) else { return }
        defaults.set(true, forKey: key)
        if libraryUpdateRestrictions.contains(UpdateRestriction.completed.rawValue) {
            libraryUpdateRestrictions.insert(UpdateRestriction.trackerFinished.rawValue)
        }
    }
}

/// J2K's "categories to include / exclude in global update": tap to include, again to exclude,
/// again to clear. Mirrors `AutoDownloadCategoriesView`.
struct UpdateCategoriesView: View {
    @Environment(AppModel.self) private var app
    @State private var categories: [CategoryRecord] = []

    var body: some View {
        @Bindable var settings = LibraryUpdateSettings.shared
        Form {
            Section {
                ForEach(choices, id: \.self) { key in
                    Button {
                        AutoDownloadCategoriesView.cycle(
                            key,
                            included: &settings.includedCategories,
                            excluded: &settings.excludedCategories
                        )
                    } label: {
                        HStack {
                            Text(key == LibraryUpdateSettings.defaultCategoryKey ? "Default" : key)
                                .foregroundStyle(.primary)
                            Spacer()
                            stateIcon(for: key, settings: settings)
                        }
                    }
                }
            } footer: {
                Text("A library update checks series in included categories; excluded ones are never checked, "
                    + "even when a series is also in an included category. Include none to check all categories. "
                    + "Updating a single category from the library ignores these.")
            }
            .themedRows()
        }
        .navigationTitle("Categories to update")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
        .task { categories = await (try? app.database.categories()) ?? [] }
    }

    /// The default category, then the user's.
    private var choices: [String] {
        [LibraryUpdateSettings.defaultCategoryKey] + categories
            .filter { $0.id != CategoryRecord.defaultID }
            .map(\.name)
    }

    @ViewBuilder
    private func stateIcon(for key: String, settings: LibraryUpdateSettings) -> some View {
        if settings.excludedCategories.contains(key) {
            Image(systemName: "minus.circle.fill").foregroundStyle(.red).accessibilityLabel("Excluded")
        } else if settings.includedCategories.contains(key) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint).accessibilityLabel("Included")
        } else {
            Image(systemName: "circle").foregroundStyle(.secondary).accessibilityLabel("Not chosen")
        }
    }
}
