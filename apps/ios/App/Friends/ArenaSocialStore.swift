import Foundation
import Observation
import os

/// Reactions and comments on the reads shown (Arena feed and profile Activity), and placing bets
/// (README v6 §3, §5).
@MainActor
@Observable
final class ArenaSocialStore {
    static let shared = ArenaSocialStore()

    private(set) var reactions: [ReadRef: [FeedReaction]] = [:]
    private(set) var comments: [ReadRef: [FeedComment]] = [:]
    private(set) var placingBet = false
    var errorMessage: String?

    @ObservationIgnored private let serviceProvider: @MainActor () -> (any ArenaSocialService)?
    @ObservationIgnored private let meProvider: @MainActor () -> String?
    private static let logger = Logger(subsystem: "Tachiyomi", category: "friends")

    init(
        service: @escaping @MainActor () -> (any ArenaSocialService)? = {
            FriendsStore.shared.service as? any ArenaSocialService
        },
        me: @escaping @MainActor () -> String? = { FriendsStore.shared.profile?.id }
    ) {
        serviceProvider = service
        meProvider = me
    }

    var me: String? {
        meProvider()
    }

    // MARK: Loading

    /// Fetches reactions and comments for these reads (rows from older servers have no ref).
    func load(_ rows: [FeedRow]) async {
        let refs = Set(rows.compactMap(\.ref))
        guard let service = serviceProvider(), !refs.isEmpty else { return }
        let ids = refs.map(\.clientID)
        do {
            async let fetchedReactions = service.reactions(clientIDs: ids)
            async let fetchedComments = service.comments(clientIDs: ids)
            let (allReactions, allComments) = try await (fetchedReactions, fetchedComments)
            let reactionsByRead = Dictionary(grouping: allReactions.filter { refs.contains($0.ref) }, by: \.ref)
            let commentsByRead = Dictionary(grouping: allComments.filter { refs.contains($0.ref) }, by: \.ref)
            for ref in refs {
                reactions[ref] = reactionsByRead[ref] ?? []
                comments[ref] = (commentsByRead[ref] ?? []).sorted { $0.createdAt < $1.createdAt }
            }
        } catch {
            Self.logger.error("Reactions load failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Reactions

    /// Tap on an emoji: yours already → removed, else set (replacing your other one).
    func toggle(_ emoji: String, on ref: ReadRef) async {
        guard let service = serviceProvider(), let me, ref.owner != me else { return }
        let before = reactions[ref] ?? []
        let (after, removing) = Self.toggled(before, emoji: emoji, me: me, ref: ref, now: Date())
        reactions[ref] = after
        Haptics.play(.selection)
        do {
            if removing {
                try await service.removeReaction(from: ref)
            } else {
                try await service.react(to: ref, emoji: emoji)
            }
        } catch {
            reactions[ref] = before
            errorMessage = error.localizedDescription
        }
    }

    /// The reactions after tapping `emoji`, and whether that removed yours.
    nonisolated static func toggled(
        _ reactions: [FeedReaction],
        emoji: String,
        me: String,
        ref: ReadRef,
        now: Date
    ) -> ([FeedReaction], removing: Bool) {
        let mine = reactions.first { $0.reactorID == me }
        var others = reactions.filter { $0.reactorID != me }
        if mine?.emoji == emoji {
            return (others, true)
        }
        others.append(FeedReaction(
            ownerID: ref.owner,
            clientID: ref.clientID,
            reactorID: me,
            emoji: emoji,
            createdAt: now
        ))
        return (others, false)
    }

    /// Each emoji with its count, in the fixed order; zero counts included.
    nonisolated static func counts(_ reactions: [FeedReaction]) -> [(emoji: String, number: Int)] {
        FeedEmoji.all.map { emoji in (emoji, reactions.count { $0.emoji == emoji }) }
    }

    // MARK: Comments

    func addComment(_ text: String, on ref: ReadRef) async -> Bool {
        guard let service = serviceProvider(), FeedComment.validBody(text) != nil else { return false }
        do {
            if let saved = try await service.comment(on: ref, body: text) {
                comments[ref, default: []].append(saved)
            }
            Haptics.play(.success)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func delete(_ comment: FeedComment) async {
        guard let service = serviceProvider(), comment.authorID == me else { return }
        let before = comments[comment.ref] ?? []
        comments[comment.ref] = before.filter { $0.id != comment.id }
        do {
            try await service.deleteComment(id: comment.id)
        } catch {
            comments[comment.ref] = before
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Bets

    func placeBet(challenge: Challenge, stake: Int) async -> Bool {
        guard let service = serviceProvider(), !placingBet,
              ArenaBets.stakes.contains(stake), ArenaBets.isOpen(challenge, now: Date()) else { return false }
        placingBet = true
        defer { placingBet = false }
        do {
            _ = try await service.placeBet(challenge: challenge.id, stake: stake)
            Haptics.play(.success)
            await FriendsStore.shared.loadArena(force: true)
            return true
        } catch {
            errorMessage = error.localizedDescription
            Haptics.play(.failure)
            return false
        }
    }
}
