import Foundation
import ImageIO
import Observation
import os
import UIKit

/// Card art and custom frames from the private buckets, kept in memory and on disk.
actor CardImageCache {
    static let shared = CardImageCache()

    private var memory: [String: CGImage] = [:]
    /// Decoded GIFs (a few: they are many frames each).
    private var animations: [String: CardFrameAnimation] = [:]
    private var order: [String] = []
    private let limit = 60
    private let folder: URL

    init(folder: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("ShioriCards", isDirectory: true)) {
        self.folder = folder
    }

    func image(bucket: String, path: String, service: (any CardService)?) async -> CGImage? {
        let key = "\(bucket)/\(path)"
        if let cached = memory[key] {
            return cached
        }
        guard let data = await data(bucket: bucket, path: path, service: service),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        remember(key, image)
        return image
    }

    /// An animated card edit's GIF, decoded; nil when missing or not decodable.
    func animation(bucket: String, path: String, service: (any CardService)?) async -> CardFrameAnimation? {
        let key = "\(bucket)/\(path)"
        if let cached = animations[key] {
            return cached
        }
        guard let data = await data(bucket: bucket, path: path, service: service),
              let animation = CardFrameAnimation.decode(data) else { return nil }
        if animations.count >= 4 {
            animations.removeAll()
        }
        animations[key] = animation
        return animation
    }

    /// The object's bytes: from the disk cache, else downloaded (and kept).
    private func data(bucket: String, path: String, service: (any CardService)?) async -> Data? {
        let key = "\(bucket)/\(path)"
        let file = folder.appendingPathComponent(FriendsHash.key(key))
        var data = try? Data(contentsOf: file)
        if data == nil, let service {
            data = try? await service.cardImage(bucket: bucket, path: path)
            if let data {
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? data.write(to: file, options: .atomic)
            }
        }
        return data
    }

    /// Puts an image in the cache (the art just uploaded, so the reveal needn't download it).
    func store(_ data: Data, bucket: String, path: String) {
        let key = "\(bucket)/\(path)"
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appendingPathComponent(FriendsHash.key(key)), options: .atomic)
    }

    private func remember(_ key: String, _ image: CGImage) {
        memory[key] = image
        order.append(key)
        if order.count > limit {
            memory[order.removeFirst()] = nil
        }
    }
}

/// Where a pull is (CARD_SPEC §8).
enum CardPullPhase: Equatable {
    case idle
    case uploading
    case summoning
    case revealed(ShioriCard)
    case failed(String)
}

/// The Shiori Cards state: the album, the feed's pulls, today's count, pulling and the custom
/// frames being forged.
@MainActor
@Observable
final class CardStore {
    static let shared = CardStore()

    private(set) var album: [ShioriCard] = []
    private(set) var feed: [ShioriCard] = []
    private(set) var pulledToday: [String: Int] = [:]
    private(set) var loaded = false
    private(set) var pull: CardPullPhase = .idle
    /// Cards whose frame just became ready, for the burst.
    private(set) var forged: Set<String> = []
    var errorMessage: String?

    @ObservationIgnored private let serviceProvider: @MainActor () -> (any CardService)?
    @ObservationIgnored private let meProvider: @MainActor () -> String?
    @ObservationIgnored private var polling: [String: Task<Void, Never>] = [:]
    /// Renders uploaded or uploading this session ("<card id>|<frame path>"; CardRenderUpload).
    @ObservationIgnored var renderUploads: Set<String> = []
    /// Renders uploaded this session, by card id, until a load brings the server's columns. Kept
    /// out of `album`: they change nothing on screen, and every album change makes the hub's lazy
    /// grid re-measure and jump while it's scrolled (the catch-up uploads one card after another).
    @ObservationIgnored private(set) var notedRenders: [String: (path: String, date: Date)] = [:]
    @ObservationIgnored let images = CardImageCache.shared
    static let pollInterval: Duration = .seconds(5)
    /// Naming (up to ~90 s, web search) runs before the AI card (~30–150 s): poll long enough for both.
    static let pollLimit: TimeInterval = 300
    /// How long after a pull a still-pending frame counts as stuck (as on Android).
    nonisolated static let stuckFrameAfter: TimeInterval = 5 * 60

    /// Whether a pending frame has waited long enough that its background job must have died.
    nonisolated static func frameLooksStuck(createdAt: Date, now: Date) -> Bool {
        now.timeIntervalSince(createdAt) > stuckFrameAfter
    }

    private static let logger = Logger(subsystem: "Tachiyomi", category: "cards")

    init(
        service: @escaping @MainActor () -> (any CardService)? = { FriendsStore.shared.service as? any CardService },
        me: @escaping @MainActor () -> String? = { FriendsStore.shared.profile?.id }
    ) {
        serviceProvider = service
        meProvider = me
    }

    var me: String? {
        meProvider()
    }

    var service: (any CardService)? {
        serviceProvider()
    }

    var zone: TimeZone {
        FriendsStore.shared.arena?.zone ?? TimeZone(identifier: Arena.fallbackZone) ?? .current
    }

    var mine: [ShioriCard] {
        album.filter { $0.owner == me }
    }

    func card(_ id: String) -> ShioriCard? {
        album.first { $0.id == id }
    }

    // MARK: Loading

    func load(force: Bool = false) async {
        guard let service, force || !loaded else { return }
        do {
            async let all = service.cards(owner: nil, limit: 500)
            async let pulls = service.cardFeed(limit: 50)
            (album, feed) = try await (all, pulls)
            loaded = true
            if let me {
                await loadPulledToday(me)
            }
            for card in album where card.owner == me && card.frameStatus.isWaiting {
                watchFrame(card)
            }
            catchUpRenders()
        } catch {
            Self.logger.error("Cards load failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func loadPulledToday(_ user: String) async {
        guard let service else { return }
        if let count = try? await service.pullsToday(user: user, day: CardAlbum.day(Date(), zone: zone)) {
            pulledToday[user] = count
        }
    }

    /// The art and (when ready) custom frame of a card; with `animated`, an animated card edit's
    /// GIF too (only the detail view and the reveal play it; thumbnails and renders stay static).
    func images(for card: ShioriCard, animated: Bool = false) async -> CardImages {
        #if DEBUG
            // DEBUG: `-cards-slow-images <seconds>` delays every card image like a slow network
            // (a random part of it, so they land one by one).
            let delay = UserDefaults.standard.double(forKey: "cards-slow-images")
            if delay > 0 {
                try? await Task.sleep(for: .seconds(Double.random(in: delay / 2 ... delay)))
            }
        #endif
        let service = service
        async let art = images.image(bucket: CardBucket.art, path: card.artPath, service: service)
        var frame: CGImage?
        if let path = card.frameImagePath {
            frame = await images.image(bucket: CardBucket.frames, path: path, service: service)
        }
        var animation: CardFrameAnimation?
        if animated, let path = card.frameAnimationPath {
            animation = await images.animation(bucket: CardBucket.frames, path: path, service: service)
        }
        // The panel without the crop's grey bars: card fronts and the original panel never show them.
        let fill = card.scores?.artFill ?? .none
        return await CardImages(art: art.map(fill.inner), customFrame: frame, animation: animation)
    }

    // MARK: Pulling

    /// Uploads the crop and pulls a card from it, named `name` when given (else the AI names it).
    /// `artFill`: the grey bars in `jpeg` (zoomed out past aspect-fill).
    func pull(jpeg: Data, context: CardSeriesContext, name: String? = nil, artFill: CardArtFill? = nil) async {
        guard let service else {
            pull = .failed("Join the Reading Arena to collect cards.")
            return
        }
        pull = .uploading
        do {
            let path = try await service.uploadCardArt(jpeg: jpeg)
            await images.store(jpeg, bucket: CardBucket.art, path: path)
            pull = .summoning
            let request = CardPullRequest(artPath: path, context: context, cardName: name, artFill: artFill)
            switch try await service.pullCard(request) {
            case let .card(card, pulls, startFrame):
                album.insert(card, at: 0)
                if card.grade.isFeedWorthy {
                    feed.insert(card, at: 0)
                }
                if let me {
                    pulledToday[me] = pulls
                }
                pull = .revealed(card)
                // The finished card for the Discord post (which waits up to 90 s for it).
                Task { await uploadRender(card) }
                if startFrame {
                    Task { try? await service.startCardFrame(cardID: card.id) }
                }
                watchFrame(card)
            case let .invalid(reason, pulls):
                if let me {
                    pulledToday[me] = pulls
                }
                pull = .failed(reason)
            }
        } catch let error as CardPullError {
            pull = .failed(error.localizedDescription)
        } catch {
            pull = .failed(Self.friendly(error))
        }
    }

    func resetPull() {
        pull = .idle
    }

    static func friendly(_ error: any Error) -> String {
        if let error = error as? FriendsError {
            return error.localizedDescription
        }
        if (error as? URLError)?.code == .timedOut {
            return "The summoning took too long. Try again in a minute."
        }
        return "Something went wrong summoning the card. Try again."
    }

    // MARK: Custom frames

    /// Polls a pending card every 5 s for up to 5 minutes until its frame is ready or failed; the fresh
    /// row replaces the whole card, so the namer's final `card_name` arrives with the frame.
    func watchFrame(_ card: ShioriCard) {
        guard card.frameStatus.isWaiting, polling[card.id] == nil, let service else { return }
        let started = Date()
        let stale = card.owner == me && Self.frameLooksStuck(createdAt: card.createdAt, now: started)
        polling[card.id] = Task { [weak self] in
            defer { Task { @MainActor in self?.polling[card.id] = nil } }
            // A frame still pending long after the pull lost its background job: ask for it again
            // (the server's lease makes a duplicate request harmless).
            if stale {
                try? await service.startCardFrame(cardID: card.id)
            }
            while !Task.isCancelled, Date().timeIntervalSince(started) < Self.pollLimit {
                try? await Task.sleep(for: Self.pollInterval)
                guard let fresh = try? await service.card(id: card.id), fresh.frameStatus != .pending else { continue }
                await self?.update(fresh)
                return
            }
        }
    }

    /// Back in the foreground: look at the pending cards again.
    func resumeWatching() {
        for card in album where card.owner == me && card.frameStatus.isWaiting {
            watchFrame(card)
        }
    }

    private func update(_ card: ShioriCard) async {
        if let index = album.firstIndex(where: { $0.id == card.id }) {
            album[index] = card
        }
        if let index = feed.firstIndex(where: { $0.id == card.id }) {
            feed[index] = card
        }
        if case let .revealed(shown) = pull, shown.id == card.id {
            pull = .revealed(card)
        }
        if card.frameStatus == .ready {
            _ = await images(for: card)
            forged.insert(card.id)
            Haptics.play(.success)
            // Re-render with the custom frame: Discord swaps the card's image.
            await uploadRender(card)
        }
    }

    /// Records an uploaded render on the card (until the next load brings the server's time).
    func noteRender(_ path: String, at date: Date, cardID: String) {
        notedRenders[cardID] = (path, date)
    }

    /// `card` with a render uploaded this session, when that one is newer than its columns.
    func withNotedRender(_ card: ShioriCard) -> ShioriCard {
        guard let noted = notedRenders[card.id],
              card.renderUpdatedAt.map({ $0 < noted.date }) ?? true else { return card }
        var card = card
        card.renderPath = noted.path
        card.renderUpdatedAt = noted.date
        return card
    }

    // MARK: Editing

    func toggleFavorite(_ card: ShioriCard) async {
        guard let service, card.owner == me, let index = album.firstIndex(where: { $0.id == card.id }) else { return }
        album[index].favorite.toggle()
        Haptics.play(.toggle)
        do {
            try await service.setFavorite(cardID: card.id, album[index].favorite)
        } catch {
            album[index].favorite = card.favorite
            errorMessage = error.localizedDescription
        }
    }

    func delete(_ card: ShioriCard) async -> Bool {
        guard let service, card.owner == me else { return false }
        do {
            try await service.deleteCard(card)
            album.removeAll { $0.id == card.id }
            feed.removeAll { $0.id == card.id }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}
