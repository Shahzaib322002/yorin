import MediaCore
import SwiftUI

/// Settings → Watching → "When I press Play" → Always ask (and Continue with last source without one): the rows Where
/// to watch opens with, above the live list: a note when Continue with last source couldn't play, "Continue with
/// Seeder" (the source this title last played on) and "Play best match", which both start at once.
struct PlayQuickStart {
    /// The title's remembered source (`LastSourcePlay.remembered`), when it has one.
    var remembered: String?
    /// Why Where to watch opened instead of playing ("Seeder doesn't have this episode").
    var note: String?
    let continueWithRemembered: () -> Void
    let playBest: () -> Void
}

/// The episode Play asked Where to watch for.
struct AskedPlay: Identifiable {
    let episode: PlayerEpisode
    var startOver = false
    /// "Seeder couldn't play it": Continue with last source didn't start.
    var note: String?

    var id: Int64 {
        episode.id
    }
}

/// "When I press Play" → Continue with last source: the title's remembered source, and the check that it has the
/// episode before the player opens (the player then stays on it until something plays, `lockedSource`).
@MainActor
enum LastSourcePlay {
    /// The source the title last played on (the player's memory), else the add-on picked for it.
    static func remembered(app: AppModel, mediaID: Int64?, entryURL: String, isStremio: Bool) -> String? {
        PlayPress.rememberedSource(
            played: StreamMemory.shared.label(mediaID: mediaID),
            picked: isStremio ? app.media.stremio.rememberedAddon(for: entryURL) : nil
        )
    }

    enum Outcome {
        case play(PlaybackSession)
        /// Where to watch, with this note.
        case ask(String)
    }

    /// `session` held to `source` when the source has the start episode (its streams first, the player never moves
    /// to another source before something plays); the note otherwise. A downloaded copy plays as always.
    static func lock(_ session: PlaybackSession, to source: String) async -> Outcome {
        guard let episode = session.startEpisode else { return .ask(PlayPress.missingNote(source)) }
        if session.localCopy?(episode.id) != nil {
            return .play(session)
        }
        let kind = session.preferredKind ?? PlayerSettings.shared.preferredKind
        var found: [MediaStream] = []
        if let byKind = session.resolveKind {
            found = await (try? byKind(episode, kind)) ?? []
        }
        if !found.contains(where: { StreamProvider.matches($0.label, provider: source) }) {
            found += await (try? session.resolve(episode)) ?? []
        }
        // A live lookup still waiting for slower add-ons: everything they answer.
        if !found.contains(where: { StreamProvider.matches($0.label, provider: source) }), let more = session.fallback {
            found += await (try? more(episode)) ?? []
        }
        switch PlayPress.resolve(found, source: source) {
        case let .ask(note):
            return .ask(note)
        case .play:
            var locked = session
            locked.lockedSource = source
            return .play(locked)
        }
    }
}

struct PlayQuickStartSection: View {
    let quickStart: PlayQuickStart

    var body: some View {
        if let note = quickStart.note {
            Section {
                Label(note, systemImage: "exclamationmark.circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("whereToWatch.note")
            }
            .themedRows()
        }
        Section {
            if let remembered = quickStart.remembered {
                row(
                    title: "Continue with \(remembered)",
                    detail: "The source you last watched this title on",
                    systemImage: "arrow.uturn.forward.circle.fill",
                    action: quickStart.continueWithRemembered
                )
                .accessibilityIdentifier("whereToWatch.continue")
            }
            row(
                title: "Play best match",
                detail: "The best stream from your sources and add-ons",
                systemImage: "play.circle.fill",
                action: quickStart.playBest
            )
            .accessibilityIdentifier("whereToWatch.playBest")
        }
        .themedRows()
    }

    private func row(
        title: String,
        detail: String,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.play(.press)
            action()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.system(size: 30))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
    }
}
