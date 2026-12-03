import Foundation
import MangaCore
import MangaData

/// What a full library update would do: the series it checks, and the rest grouped by why
/// they are skipped. Built off the main actor; pure, so it is tested directly.
struct LibraryUpdatePreview: Equatable, Sendable {
    struct Entry: Identifiable, Hashable, Sendable {
        let item: LibraryManga
        let sourceName: String
        let trackStatus: TrackStatusBadge?
        let decision: LibraryUpdateDecision

        var id: Int64 {
            item.id
        }

        /// Set to only fetch once ("never update this").
        var neverUpdates: Bool {
            item.manga.updateStrategy == UpdateStrategy.onlyFetchOnce.rawValue
        }

        var sourceStatus: MangaStatus? {
            MangaStatus(rawValue: item.manga.status).flatMap { $0 == .unknown ? nil : $0 }
        }

        func matches(_ query: String) -> Bool {
            item.manga.title.localizedCaseInsensitiveContains(query)
                || sourceName.localizedCaseInsensitiveContains(query)
        }
    }

    struct Group: Identifiable, Hashable, Sendable {
        let reason: LibraryUpdateSkipReason
        var entries: [Entry]

        var id: LibraryUpdateSkipReason {
            reason
        }
    }

    var willUpdate: [Entry] = []
    /// In precedence order, empty groups left out.
    var skipped: [Group] = []

    var skippedCount: Int {
        skipped.reduce(0) { $0 + $1.entries.count }
    }

    /// "42 will be checked · 118 skipped".
    var summary: String {
        "\(willUpdate.count) will be checked · \(skippedCount) skipped"
    }

    static func build(
        _ items: [LibraryManga],
        rules: LibraryUpdateRules,
        tracks: [Int64: [LibraryTrack]],
        sourceNames: [Int64: String]
    ) -> LibraryUpdatePreview {
        var willUpdate: [Entry] = []
        var skipped: [LibraryUpdateSkipReason: [Entry]] = [:]
        for item in items {
            let status = TrackStatusBadge.summary(tracks[item.id] ?? [])
            let decision = LibraryUpdateLogic.decision(for: item, rules: rules, trackStatus: status)
            let entry = Entry(
                item: item,
                sourceName: sourceNames[item.manga.source] ?? "",
                trackStatus: status,
                decision: decision
            )
            if let reason = decision.skipReason {
                skipped[reason, default: []].append(entry)
            } else {
                willUpdate.append(entry)
            }
        }
        func sorted(_ entries: [Entry]) -> [Entry] {
            entries.sorted { $0.item.manga.title.localizedStandardCompare($1.item.manga.title) == .orderedAscending }
        }
        return LibraryUpdatePreview(
            willUpdate: sorted(willUpdate),
            skipped: skipped.keys.sorted().map { Group(reason: $0, entries: sorted(skipped[$0] ?? [])) }
        )
    }

    /// Only entries whose title or source contains `query`, and the groups that still have some.
    func matching(_ query: String) -> LibraryUpdatePreview {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return self }
        return LibraryUpdatePreview(
            willUpdate: willUpdate.filter { $0.matches(query) },
            skipped: skipped
                .map { Group(reason: $0.reason, entries: $0.entries.filter { $0.matches(query) }) }
                .filter { !$0.entries.isEmpty }
        )
    }
}

extension LibraryUpdateSkipReason {
    /// The setting that causes this skip, as a page to open.
    var settingsRoute: (title: String, route: Route)? {
        switch self {
        case .excludedCategory, .notIncluded: ("Categories to update", .libraryUpdateCategories)
        case .completed, .trackerFinished, .hasUnread, .notStarted: ("Library update settings", .librarySettings)
        case .outsideCategory, .onlyFetchOnce: nil
        }
    }
}
