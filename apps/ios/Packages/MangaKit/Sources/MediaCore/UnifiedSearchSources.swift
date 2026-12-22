import Foundation

/// How one source's search ended. A source that fails or runs out of time is skipped, never waited on.
public enum SourceSearchOutcome<Item: Sendable>: Sendable {
    case results([Item])
    case failed(String)
    case timedOut
}

/// Per-source results of one section (Anime's sources, Manga's sources): the section shows what has arrived, and
/// is done once every source has an outcome (results, failure or timeout).
public struct SourceSearchProgress<ID: Hashable & Sendable, Item: Sendable>: Sendable {
    public let order: [ID]
    public private(set) var outcomes: [ID: SourceSearchOutcome<Item>] = [:]

    public init(order: [ID]) {
        self.order = order
    }

    public mutating func record(_ outcome: SourceSearchOutcome<Item>, for id: ID) {
        guard order.contains(id) else { return }
        outcomes[id] = outcome
    }

    /// True once no source is still being asked.
    public var isDone: Bool {
        outcomes.count >= Set(order).count
    }

    /// The items that have arrived, in source order.
    public var items: [Item] {
        order.flatMap { id -> [Item] in
            if case let .results(items) = outcomes[id] {
                items
            } else {
                []
            }
        }
    }

    /// Sources that failed or timed out.
    public var skipped: [ID] {
        order.filter { id in
            switch outcomes[id] {
            case .failed, .timedOut: true
            default: false
            }
        }
    }
}

public extension UnifiedSearch {
    /// The section of an add-on catalog's results. A CloudStream extension whose `tvTypes` are all anime (Anime,
    /// AnimeMovie, OVA) files everything under Anime, whatever type its catalog declares (they often say `movie` or
    /// `series`); a mixed or non-anime extension follows the catalog's type.
    static func section(forCatalogType type: String, extensionTypes: [String]?) -> Section? {
        let base = section(forCatalogType: type)
        guard base != nil else { return base }
        let serves = CloudStreamModes.serves(extensionTypes: extensionTypes)
        return serves.anime && !serves.moviesTV ? .anime : base
    }

    /// How long one source search may take, like the rest of the app's source calls.
    static let sourceTimeout: Duration = .seconds(25)

    /// Searches every id at once; `onOutcome` runs for each as it finishes (not after the slowest). One that throws
    /// or takes longer than `timeout` (even if it ignores cancellation) reports `.failed` / `.timedOut` and the
    /// others carry on. Returns when every id has reported.
    @MainActor static func runSources<ID: Hashable & Sendable, Item: Sendable>(
        _ ids: [ID],
        timeout: Duration = sourceTimeout,
        perform: @escaping @Sendable (ID) async throws -> [Item],
        onOutcome: (ID, SourceSearchOutcome<Item>) async -> Void
    ) async {
        await withTaskGroup(of: (ID, SourceSearchOutcome<Item>).self) { group in
            for id in ids {
                group.addTask {
                    do {
                        let items = try await StremioClient.withTimeout(timeout) { try await perform(id) }
                        return (id, .results(items))
                    } catch StremioError.timedOut {
                        return (id, .timedOut)
                    } catch {
                        return (id, .failed(error.localizedDescription))
                    }
                }
            }
            for await (id, outcome) in group {
                await onOutcome(id, outcome)
            }
        }
    }
}
