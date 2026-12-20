import SwiftUI

/// The repository page's search and chips: what is shown out of a repository's lists.
struct RepositoryFilter: Equatable {
    enum Status: String, CaseIterable, Identifiable {
        case all = "All"
        case installed = "Installed"
        case updates = "Updates"
        case notInstalled = "Not installed"

        var id: String {
            rawValue
        }
    }

    enum Language: Hashable {
        /// The user's languages (Settings › Sources › Languages): today's behaviour.
        case yours
        case all
        case only(String)
    }

    var query = ""
    var status = Status.all
    var language = Language.yours
    var showsAdult = false

    var isDefault: Bool {
        self == RepositoryFilter()
    }

    /// Lower case, no accents, so "Pokemon" finds "Pokémon".
    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Keeps the ids of `lists` that pass the chips and the search. `lists` already holds the user's languages for
    /// `.yours` (see `languagesForLists`).
    func apply(_ lists: SourcesLogic.Lists, items: [String: AvailableItem]) -> SourcesLogic.Lists {
        let needle = Self.fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        let wantedKey: String? = if case let .only(code) = language {
            SourcesLogic.languageKey(code)
        } else {
            nil
        }
        func keep(_ id: String) -> Bool {
            guard let item = items[id] else { return false }
            if item.nsfw, !showsAdult {
                return false
            }
            if let wantedKey, SourcesLogic.languageKey(item.lang) != wantedKey {
                return false
            }
            if needle.isEmpty {
                return true
            }
            let haystack = [item.name, item.id, item.lang, SourceSections.languageName(item.lang)]
            return haystack.contains { Self.fold($0).contains(needle) }
        }
        let installed = status == .notInstalled ? [] : lists.installed.filter(keep)
        let updates = lists.updates.filter(keep)
        return SourcesLogic.Lists(
            installed: status == .updates ? updates : installed,
            notInstalled: status == .installed || status == .updates ? [] : lists.notInstalled.filter(keep),
            updates: updates
        )
    }

    /// The languages the base lists are cut to: yours for `.yours`, none (all) otherwise.
    func languagesForLists(_ yours: Set<String>) -> Set<String> {
        language == .yours ? yours : []
    }
}

/// A small capsule for the repository page's filters: a label, an optional chevron for menus, filled when it
/// narrows the list. The hit area is at least 44 pt tall.
struct FilterChip: View {
    let title: String
    var systemImage: String?
    var menu = false
    var active = false

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage).font(.caption.weight(.semibold))
            }
            Text(title).lineLimit(1)
            if menu {
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
            }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(active ? palette.onPrimary : palette.readableAccent(on: palette.background))
        .padding(.horizontal, 12)
        .frame(minHeight: 34)
        .background(active ? palette.primary : palette.primary.opacity(0.14), in: Capsule())
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}
