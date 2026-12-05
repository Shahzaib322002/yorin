import MediaCore
import SwiftUI
import UniformTypeIdentifiers

/// Audio, then the subtitle tracks by where they come from (Embedded, From the stream, Online, Custom) with the
/// selected one marked, the actions (Search online, Load file…), and the settings grouped as Appearance and Timing.
struct PlayerTracksPanel: View {
    let model: PlayerModel

    @State private var importing = false

    var body: some View {
        VStack(spacing: 8) {
            if model.availableKinds.count > 1 {
                PlayerSectionHeader(title: model.availableKinds.contains(.raw) ? "Version" : "Sub / Dub")
                PlayerKindPicker(model: model)
            }
            if model.audioOptions.count > 1 {
                PlayerSectionHeader(title: "Audio")
                ForEach(model.audioOptions) { option in
                    PlayerChoiceRow(
                        title: option.name,
                        detail: option.language.map { MediaLanguage.displayName($0) },
                        selected: model.selectedAudioID == option.id
                    ) { model.chooseAudio(option.id) }
                }
            }
            PlayerSectionHeader(title: "Subtitles")
            PlayerChoiceRow(title: "Off", selected: model.selectedSubtitle == nil) { model.chooseSubtitle(nil) }
            let listing = PlayerSubtitleGroups.listing(model)
            ForEach(listing.groups, id: \.title) { group in
                PlayerSubheader(title: group.title, systemImage: group.systemImage)
                ForEach(group.tracks, id: \.url) { ref in
                    PlayerSubtitleRow(ref: ref, origin: group.origin(ref), selected: model.selectedSubtitle == ref) {
                        model.chooseSubtitle(ref)
                    }
                }
            }
            if listing.hidden > 0 || (model.showAllSubtitleLanguages && listing.filters) {
                PlayerShowAllLanguagesRow(model: model, hidden: listing.hidden)
            }
            HStack(spacing: 8) {
                panelButton("Search online", image: "magnifyingglass") { model.open(.onlineSubtitles) }
                panelButton("Load file…", image: "doc.badge.plus") { importing = true }
            }
            .padding(.top, 6)
            PlayerSectionHeader(title: "Appearance")
            Button { model.open(.subtitleStyle) } label: {
                HStack {
                    Label("Style, size and position", systemImage: "textformat")
                    Spacer()
                    Text("\(Int(model.settings.subtitleSize)) pt")
                        .foregroundStyle(.white.opacity(0.6))
                        .monospacedDigit()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .padding(.vertical, 11)
                .padding(.horizontal, 14)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if model.selectedSubtitle != nil {
                PlayerSubtitleTiming(model: model)
            }
        }
        .padding(.top, 8)
        .fileImporter(
            isPresented: $importing,
            allowedContentTypes: PlayerSubtitleGroups.fileTypes,
            allowsMultipleSelection: false
        ) { result in
            if case let .success(urls) = result, let url = urls.first {
                model.loadSubtitleFile(url)
            }
        }
    }

    private func panelButton(_ title: String, image: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: image)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(.white.opacity(0.1), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The subtitle list's groups, in panel order; empty groups are left out.
@MainActor
enum PlayerSubtitleGroups {
    struct Group {
        let title: String
        let systemImage: String
        let tracks: [SubtitleRef]
        var origin: (SubtitleRef) -> String? = { _ in nil }
    }

    /// The groups, how many tracks the subtitle languages hid, and whether the languages filter at all
    /// (`docs/subtitle-languages.md`): once the list is chosen, every section lists only its languages (the selected
    /// track always), tracks without a language go under Other, custom files always show.
    struct Listing {
        var groups: [Group]
        var hidden: Int
        var filters: Bool
    }

    static func listing(_ model: PlayerModel) -> Listing {
        let settings = model.settings
        let chosen = settings.subtitleLanguagesChosen
        let shown = { (refs: [SubtitleRef]) in
            SubtitleLanguages.shown(
                refs,
                languages: settings.subtitleLanguages,
                chosen: chosen,
                showAll: model.showAllSubtitleLanguages,
                selected: model.selectedSubtitle
            )
        }
        let embedded = shown(model.subtitleTracks.filter { SubtitleSelection.embeddedIndex($0) != nil })
        let stream = shown(model.subtitleTracks.filter { SubtitleSelection.embeddedIndex($0) == nil })
        let online = (model.onlineSubtitles + model.catSubtitles).filter { ref in
            !model.subtitleTracks.contains { $0.url == ref.url }
        }
        // Online results show once picked (or when few); the full list lives in Search online.
        let shownOnline = shown(online.filter { $0 == model.selectedSubtitle || model.catSubtitles.contains($0) }
            + (online.count <= 6 ? online.filter { model.onlineSubtitles.contains($0) && $0 != model.selectedSubtitle }
                : []))
        let onlineOrigin = { (ref: SubtitleRef) -> String? in
            model.catSubtitles.contains(ref) ? "SubtitleCat" : "OpenSubtitles"
        }
        let catalog: [Group] = [
            Group(title: "Embedded", systemImage: "film", tracks: embedded.known),
            Group(title: "From the stream", systemImage: "antenna.radiowaves.left.and.right", tracks: stream.known),
            Group(title: "Online", systemImage: "globe", tracks: shownOnline.known, origin: onlineOrigin),
            Group(title: "Other", systemImage: "questionmark.bubble",
                  tracks: embedded.other + stream.other + shownOnline.other) { ref in
                shownOnline.other.contains(ref) ? onlineOrigin(ref) : nil
            },
            Group(title: "Custom", systemImage: "doc.text", tracks: model.customSubtitles) { _ in "Your file" },
        ]
        return Listing(
            groups: catalog.filter { !$0.tracks.isEmpty },
            hidden: embedded.hidden + stream.hidden + shownOnline.hidden,
            filters: chosen && !settings.subtitleLanguages.isEmpty
        )
    }

    /// .srt .ass .ssa .vtt .sub and zips of them.
    static let fileTypes: [UTType] = {
        let types = SubtitleFiles.extensions.compactMap { UTType(filenameExtension: $0) }
        return types.isEmpty ? [.data] : types + [.plainText]
    }()
}

/// "3 more in other languages" with the Show all languages switch (this playback only).
struct PlayerShowAllLanguagesRow: View {
    let model: PlayerModel
    let hidden: Int

    var body: some View {
        Toggle(isOn: Binding { model.showAllSubtitleLanguages } set: { model.showAllSubtitleLanguages = $0 }) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Show all languages").font(.subheadline.weight(.semibold))
                Text(model.showAllSubtitleLanguages ? "Showing every language for this video"
                    : "\(hidden) more in other languages")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 14)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityIdentifier("player.subtitles.showAll")
    }
}

/// A small group title inside the Subtitles section.
struct PlayerSubheader: View {
    let title: String
    let systemImage: String

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white.opacity(0.7))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
    }
}

/// A subtitle track: flag and language name, the track's own label and origin under it, a check when selected.
struct PlayerSubtitleRow: View {
    let ref: SubtitleRef
    var origin: String?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.play(.selection)
            action()
        } label: {
            HStack(spacing: 12) {
                Text(SubtitleLanguages.flag(ref.lang) ?? "💬")
                    .font(.title3)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(selected ? .semibold : .regular)).lineLimit(1)
                    if let detail {
                        Text(detail).font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                }
            }
            .padding(.vertical, 9)
            .padding(.horizontal, 12)
            .background {
                RoundedRectangle(cornerRadius: 12)
                    .fill(.white.opacity(selected ? 0.16 : 0.06))
                    .overlay {
                        if selected {
                            RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.5), lineWidth: 1)
                        }
                    }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The language's name, or the label when the language is unknown (custom files without a hint).
    private var title: String {
        guard let lang = ref.lang, !lang.isEmpty else { return ref.label }
        return MediaLanguage.displayName(lang)
    }

    private var detail: String? {
        let label = ref.label == title ? nil : ref.label
        let parts = [label, origin].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// The delay stepper and two-tap sync.
struct PlayerSubtitleTiming: View {
    let model: PlayerModel

    var body: some View {
        VStack(spacing: 8) {
            PlayerSectionHeader(title: "Timing")
            HStack {
                Button { model.setSubtitleDelay(model.subtitleDelayMs - 100) } label: {
                    Image(systemName: "minus.circle.fill").font(.title2)
                }
                .accessibilityLabel("Earlier")
                Slider(
                    value: Binding(
                        get: { Double(model.subtitleDelayMs) / 1000 },
                        set: { model.setSubtitleDelay(Int64(($0 * 10).rounded() * 100)) }
                    ),
                    in: -10 ... 10
                )
                Button { model.setSubtitleDelay(model.subtitleDelayMs + 100) } label: {
                    Image(systemName: "plus.circle.fill").font(.title2)
                }
                .accessibilityLabel("Later")
            }
            .buttonStyle(.plain)
            HStack {
                Text(String(format: "%+.1f s", Double(model.subtitleDelayMs) / 1000))
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                if abs(model.subtitleSkew - 1) > 0.0005 {
                    Text(String(format: "· %.3f×", model.subtitleSkew))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.7))
                }
                Spacer()
                if model.subtitleDelayMs != 0 || model.subtitleSkew != 1 {
                    Button("Reset") { model.resetSync() }.font(.subheadline)
                }
            }
            HStack(spacing: 8) {
                syncButton("Voice heard", image: "waveform", mark: .voice)
                syncButton("Subtitle seen", image: "captions.bubble.fill", mark: .subtitle)
            }
            Text(hint)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.6))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var hint: String {
        switch model.syncSession.waitingFor {
        case .voice: "Now tap Voice heard when the line is spoken."
        case .subtitle: "Now tap Subtitle seen when its subtitle appears."
        case nil: "Out of sync? Tap Voice heard when a line is spoken and Subtitle seen when it shows, in "
            + "either order. Do it again a few minutes later to fix drift too."
        }
    }

    private func syncButton(_ title: String, image: String, mark: SubtitleSyncSession.Mark) -> some View {
        let waiting = model.syncSession.waitingFor == mark
        return Button { model.markSync(mark) } label: {
            Label(title, systemImage: image)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(.white.opacity(waiting ? 0.3 : 0.1), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Two-tap subtitle sync")
    }
}
