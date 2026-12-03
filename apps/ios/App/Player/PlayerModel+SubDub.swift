import Foundation
import MediaCore

/// Sub or dub: the title's one remembered choice (shared with the show page and the source sheet), streams asked
/// for in that kind with a short notice when it isn't there, and the matching audio track of a multi-audio stream.
extension PlayerModel {
    /// The kind playback aims for: a switch made in this player, else the title's remembered choice, else what the
    /// show page passed, else the default from Settings.
    var wantedKind: StreamKind? {
        kindOverride ?? trackMemory.kind(for: memoryKey) ?? session.preferredKind ?? settings.preferredKind
    }

    /// What is playing now, for the quick switch: the selected audio track of a stream with both, else the stream's
    /// kind, else the choice.
    var currentKind: StreamKind {
        if audioTracksOfferBoth, let id = selectedAudioID,
           let track = audioTracks.first(where: { $0.id == id }),
           let kind = SubDubChoice.kind(of: track) {
            return kind
        }
        if let active = activeStream, !SubDubChoice.isMultiAudio(active) {
            let kind = SubDubChoice.effectiveKind(active)
            if kind != .unknown {
                return kind
            }
        }
        return wantedKind ?? .unknown
    }

    /// The title's choice changes here, for this player and every later one.
    func rememberKind(_ kind: StreamKind) {
        kindOverride = kind
        trackMemory.setKind(kind, for: memoryKey)
    }

    /// The streams for `target` in the wanted kind. When the source has none of that kind (or fails on it), the
    /// other kind plays and `notify` leaves a notice for the load: "Dub not available for this episode, playing Sub".
    func resolveStreams(_ target: PlayerEpisode, notify: Bool = true) async throws -> [MediaStream] {
        guard let byKind = session.resolveKind else { return try await session.resolve(target) }
        let wanted = wantedKind
        guard let wanted, wanted == .sub || wanted == .dub else { return try await byKind(target, wanted) }
        var firstError: Error?
        do {
            let list = try await byKind(target, wanted)
            if !list.isEmpty {
                return list
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            firstError = error
        }
        let other: StreamKind = wanted == .dub ? .sub : .dub
        guard let list = try? await byKind(target, other), !list.isEmpty else {
            if let firstError {
                throw firstError
            }
            return []
        }
        if notify {
            let wantedTitle = SubDubChoice.title(wanted)
            kindNotice = "\(wantedTitle) not available for this episode, playing \(SubDubChoice.title(other))"
        }
        return list
    }

    /// Tells the viewer when the first stream isn't the kind they chose.
    func announceKindFallback(playing stream: MediaStream) {
        let notice = kindNotice
            ?? (session.kind == .anime ? SubDubChoice.fallbackNotice(wanted: wantedKind, playing: stream) : nil)
        kindNotice = nil
        if let notice {
            flash(notice)
        }
    }

    // MARK: Audio tracks

    var audioTracks: [SubDubChoice.AudioTrack] {
        audioOptions.map { SubDubChoice.AudioTrack(id: $0.id, language: $0.language, name: $0.name) }
    }

    /// The loaded anime stream has the original audio and a dub: the quick switch changes track, not stream.
    var audioTracksOfferBoth: Bool {
        session.kind == .anime && SubDubChoice.tracksOfferBoth(audioTracks)
    }

    /// Dub languages in order: the viewer's subtitle languages (what they read is what they want to hear), then
    /// English.
    var dubLanguages: [String] {
        settings.subtitleLanguages.filter { !MediaLanguage.matches($0, "ja") } + ["en"]
    }

    /// The audio track the title's choice asks for, nil to keep the stream's.
    func kindAudioTrack(_ kind: StreamKind?) -> Int? {
        SubDubChoice.audioTrack(audioTracks, kind: kind, dubLanguages: dubLanguages)
    }

    func applyKindToAudio(_ kind: StreamKind) {
        guard let id = kindAudioTrack(kind), id != selectedAudioID else { return }
        selectAudio(id)
    }

    /// Sub turns the preferred subtitles on, dub turns them off (unless the title remembers a language).
    func applyKindToSubtitles(_ kind: StreamKind) {
        subtitleUserChosen = false
        let result = SubtitleSelection.pick(
            tracks: allSubtitleTracks,
            kind: kind,
            memory: trackMemory.choice(for: memoryKey),
            preferred: settings.subtitleLanguages
        )
        switch result.pick {
        case let .track(ref):
            if ref != selectedSubtitle {
                selectSubtitle(ref, user: false)
            }
        case .off, .none:
            if selectedSubtitle != nil {
                selectSubtitle(nil, user: false)
            }
        }
    }
}
