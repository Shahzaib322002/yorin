import CoreGraphics
import Observation

/// The carousel's full card images (§14): the centred card and its ±2 neighbours load ahead, a
/// few stay in memory (LRU) and loads for cards that left the window are cancelled. Until a card's
/// images are here, the carousel shows its album thumbnail.
@MainActor
@Observable
final class CardCarouselLoader {
    typealias Fetch = @MainActor (ShioriCard, _ animated: Bool) async -> CardImages

    /// Cards whose full images are kept (the window of 5 plus a little slack).
    static let memoryLimit = 7

    private(set) var images: [String: CardImages] = [:]
    @ObservationIgnored private var order: [String] = []
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    /// Cards loaded with their GIF (only the centred one plays it).
    @ObservationIgnored private var animated: Set<String> = []
    @ObservationIgnored private var currentID: String?
    @ObservationIgnored private let fetch: Fetch
    @ObservationIgnored private let lookup: @MainActor (String) -> ShioriCard?

    init(
        fetch: @escaping Fetch = { await CardStore.shared.images(for: $0, animated: $1) },
        lookup: @escaping @MainActor (String) -> ShioriCard? = { CardStore.shared.card($0) }
    ) {
        self.fetch = fetch
        self.lookup = lookup
    }

    /// The ids being loaded right now.
    var loading: Set<String> {
        Set(tasks.keys)
    }

    /// What to start and what to cancel for `window` (current first): start the ones neither
    /// loaded nor loading, cancel the loads outside it.
    nonisolated static func plan(
        window: [String],
        loading: Set<String>,
        loaded: Set<String>
    ) -> (start: [String], cancel: [String]) {
        let inside = Set(window)
        let start = window.filter { !loading.contains($0) && !loaded.contains($0) }
        let cancel = loading.filter { !inside.contains($0) }.sorted()
        return (start, cancel)
    }

    /// Moves the window to `index` of `ids`.
    func update(ids: [String], index: Int) {
        let window = CardPager(ids: ids).prefetchWindow(index).map { ids[$0] }
        let current = window.first
        // The centred card plays its GIF: reload it with the animation when it came in still (the
        // still stays on screen meanwhile).
        var loaded = Set(images.keys)
        if let current, !animated.contains(current), lookup(current)?.frameAnimationPath != nil {
            loaded.remove(current)
        }
        let plan = Self.plan(window: window, loading: loading, loaded: loaded)
        for id in plan.cancel {
            tasks.removeValue(forKey: id)?.cancel()
        }
        currentID = current
        for id in plan.start {
            start(id, animated: id == current)
        }
    }

    private func start(_ id: String, animated wantsGIF: Bool) {
        guard let card = lookup(id) else { return }
        tasks[id] = Task { [weak self, fetch] in
            let loaded = await fetch(card, wantsGIF)
            guard !Task.isCancelled else { return }
            self?.finish(id, loaded, animated: wantsGIF)
        }
    }

    /// Loads `id` again (its custom frame landed); what is on screen stays until then.
    func refresh(_ id: String) {
        tasks.removeValue(forKey: id)?.cancel()
        start(id, animated: id == currentID)
    }

    func cancelAll() {
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
    }

    private func finish(_ id: String, _ loaded: CardImages, animated wasAnimated: Bool) {
        tasks[id] = nil
        images[id] = loaded
        if wasAnimated {
            animated.insert(id)
        }
        order.removeAll { $0 == id }
        order.append(id)
        while order.count > Self.memoryLimit {
            forget(order.removeFirst())
        }
        // Came in still as a neighbour but is centred now: fetch it again with its GIF.
        if id == currentID, !wasAnimated, lookup(id)?.frameAnimationPath != nil {
            start(id, animated: true)
        }
    }

    private func forget(_ id: String) {
        images[id] = nil
        animated.remove(id)
        order.removeAll { $0 == id }
    }
}
