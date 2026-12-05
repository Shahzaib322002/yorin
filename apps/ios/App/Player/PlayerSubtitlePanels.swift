import MediaCore
import SwiftUI

/// A frame of "video" with sample lines in the current style; it updates as the controls move.
struct SubtitleStylePreview: View {
    let style: SubtitleStyle

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.32, green: 0.45, blue: 0.62), Color(red: 0.86, green: 0.6, blue: 0.42)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                // A horizon and a sun, so contrast against light and dark parts shows.
                Circle()
                    .fill(Color(red: 1, green: 0.88, blue: 0.62))
                    .frame(width: geometry.size.width * 0.18)
                    .offset(x: geometry.size.width * 0.22, y: -geometry.size.height * 0.1)
                Rectangle()
                    .fill(Color(red: 0.16, green: 0.22, blue: 0.2))
                    .frame(height: geometry.size.height * 0.38)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                SubtitleCanvas(
                    top: [],
                    bottom: ["I'll keep walking until I reach the end.", "<i>Even if it takes a thousand years.</i>"],
                    style: style,
                    size: geometry.size
                )
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityLabel("Subtitle preview")
    }
}

/// Size, weight, colour, background, edge and position, for the player sheet and Settings → Watching.
struct SubtitleStyleControls: View {
    @Bindable var settings: PlayerSettings
    /// The player's dark glass styling for the labels.
    var inPlayer = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            row("Size") {
                HStack {
                    Image(systemName: "textformat.size.smaller")
                    Slider(value: $settings.subtitleSize, in: 12 ... 40, step: 1)
                    Image(systemName: "textformat.size.larger")
                }
            }
            row("Weight") {
                Picker("Weight", selection: $settings.subtitleWeight) {
                    ForEach(SubtitleWeight.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            row("Text colour") {
                HStack(spacing: 12) {
                    ForEach(SubtitleColor.allCases) { color in
                        Button {
                            Haptics.play(.selection)
                            settings.subtitleColor = color
                        } label: {
                            Circle()
                                .fill(color.color)
                                .frame(width: 30, height: 30)
                                .overlay {
                                    Circle().strokeBorder(.primary.opacity(0.25), lineWidth: 1)
                                }
                                .overlay {
                                    if settings.subtitleColor == color {
                                        Image(systemName: "checkmark").font(.caption.weight(.bold))
                                            .foregroundStyle(.black)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(color.title)
                        .accessibilityAddTraits(settings.subtitleColor == color ? .isSelected : [])
                    }
                }
            }
            row("Background \(Int((settings.subtitleBackgroundOpacity * 100).rounded()))%") {
                Slider(value: $settings.subtitleBackgroundOpacity, in: 0 ... 1, step: 0.05)
            }
            row("Edge") {
                Picker("Edge", selection: $settings.subtitleEdge) {
                    ForEach(SubtitleEdge.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            row("Position") {
                HStack {
                    Image(systemName: "arrow.down.to.line")
                    Slider(value: $settings.subtitlePosition, in: 0 ... 0.4)
                    Image(systemName: "arrow.up.to.line")
                }
            }
            Button("Reset to default") { settings.resetSubtitleStyle() }
                .font(.subheadline)
        }
    }

    private func row(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(inPlayer ? AnyShapeStyle(.white.opacity(0.6)) : AnyShapeStyle(.secondary))
                .textCase(.uppercase)
            content()
        }
    }
}

/// The style sheet inside the player: live preview on top, controls below.
struct PlayerSubtitleStylePanel: View {
    let model: PlayerModel

    var body: some View {
        VStack(spacing: 16) {
            SubtitleStylePreview(style: model.settings.subtitleStyle)
            SubtitleStyleControls(settings: model.settings)
        }
        .padding(.top, 8)
        .accessibilityIdentifier("player.subtitleStyle")
    }
}

/// Online subtitles for this episode: OpenSubtitles (fetched when the sheet opens, wanted languages first) and
/// SubtitleCat (searched on request; a release's languages load when it is opened). Both show only the subtitle
/// languages from Settings unless "Show all languages" is on.
struct PlayerOnlineSubtitlesPanel: View {
    let model: PlayerModel

    @State private var openRelease: String?

    var body: some View {
        VStack(spacing: 8) {
            Toggle(isOn: Binding { model.showAllSubtitleLanguages } set: { model.showAllSubtitleLanguages = $0 }) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Show all languages").font(.subheadline.weight(.semibold))
                    Text(languagesLine).font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 14)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))

            PlayerSectionHeader(title: "OpenSubtitles")
            openSubtitles
            PlayerSectionHeader(title: "SubtitleCat")
            subtitleCat
        }
        .padding(.top, 8)
        .task { await model.loadOnlineSubtitles() }
    }

    private var languagesLine: String {
        let names = model.settings.subtitleLanguages.map { MediaLanguage.displayName($0) }
        return names.isEmpty ? "Every language" : "Otherwise only " + names.joined(separator: ", ")
    }

    @ViewBuilder
    private var openSubtitles: some View {
        switch model.onlineState {
        case .idle, .loading:
            ProgressView("Searching OpenSubtitles…").tint(.white).padding(.vertical, 16)
        case .unavailable:
            message(
                "No IMDb id for this title",
                "OpenSubtitles finds subtitles by IMDb id. Titles from Stremio add-ons and Cinemeta have one."
            )
        case .loaded:
            let shown = model.shownOnlineSubtitles
            if shown.isEmpty {
                message(
                    "Nothing in your languages",
                    model.onlineSubtitles.isEmpty
                        ? "OpenSubtitles has no subtitles for \(model.episode.shortLabel)."
                        : "\(model.onlineSubtitles.count) in other languages. Turn on Show all languages."
                )
            }
            ForEach(shown, id: \.url) { ref in
                PlayerSubtitleRow(ref: ref, origin: "OpenSubtitles", selected: model.selectedSubtitle == ref) {
                    model.chooseSubtitle(ref)
                }
            }
        }
    }

    @ViewBuilder
    private var subtitleCat: some View {
        switch model.catState {
        case .idle:
            Button {
                Task { await model.searchSubtitleCat() }
            } label: {
                Label("Search SubtitleCat for “\(model.subtitleCatQuery)”", systemImage: "magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(.white.opacity(0.1), in: Capsule())
            }
            .buttonStyle(.plain)
        case .loading:
            ProgressView("Searching SubtitleCat…").tint(.white).padding(.vertical, 16)
        case .loaded, .unavailable:
            if let error = model.catError {
                message("SubtitleCat didn't answer", error)
                Button("Try again") { Task { await model.searchSubtitleCat() } }
                    .font(.subheadline.weight(.semibold))
            } else if model.catReleases.isEmpty {
                message("Nothing found", "SubtitleCat has nothing for “\(model.subtitleCatQuery)”.")
            }
            ForEach(model.catReleases) { release in
                releaseRow(release)
            }
        }
    }

    private func releaseRow(_ release: SubtitleCat.Release) -> some View {
        let open = openRelease == release.pageURL
        return VStack(spacing: 6) {
            Button {
                Haptics.play(.selection)
                openRelease = open ? nil : release.pageURL
                if !open {
                    Task { await model.openCatRelease(release) }
                }
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(release.title).font(.subheadline.weight(.medium)).lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(releaseFacts(release)).font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: open ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.6))
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 14)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                if let downloads = model.shownCatDownloads(release) {
                    if downloads.isEmpty {
                        Text(model.catDownloads[release.pageURL]?.isEmpty == false
                            ? "None in your languages. Turn on Show all languages."
                            : "No ready subtitles in this release.")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    ForEach(downloads, id: \.url) { download in
                        let ref = SubtitleCat.ref(download, release: release)
                        PlayerSubtitleRow(ref: ref, origin: "SubtitleCat", selected: model.selectedSubtitle == ref) {
                            model.chooseCat(download, release: release)
                        }
                        .padding(.leading, 12)
                    }
                } else {
                    ProgressView().tint(.white).padding(.vertical, 6)
                }
            }
        }
    }

    private func releaseFacts(_ release: SubtitleCat.Release) -> String {
        [
            release.originalLanguage.map { "From \($0)" },
            release.languageCount.map { "\($0) language\($0 == 1 ? "" : "s")" },
            release.size,
        ].compactMap(\.self).joined(separator: " · ")
    }

    private func message(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "captions.bubble").font(.title2)
            Text(title).font(.headline)
            Text(detail).font(.footnote).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
        }
        .padding(.vertical, 14)
    }
}

/// Minutes, the end of this episode, or the end of the next few.
struct PlayerSleepTimerPanel: View {
    let model: PlayerModel

    var body: some View {
        VStack(spacing: 8) {
            if let timer = model.sleepTimer {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Label(timer.label(at: context.date), systemImage: "moon.zzz.fill")
                        .font(.title2.monospacedDigit().weight(.bold))
                        .padding(.vertical, 8)
                }
                PlayerChoiceRow(title: "Turn off", selected: false) { model.setSleepTimer(nil) }
            }
            PlayerSectionHeader(title: "After")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 70), spacing: 8)], spacing: 8) {
                ForEach(SleepTimer.minuteChoices, id: \.self) { minutes in
                    chip("\(minutes) min", selected: model.sleepTimer?.mode == .minutes(minutes)) {
                        model.setSleepTimer(.minutes(minutes))
                    }
                }
            }
            PlayerSectionHeader(title: "At the end of")
            PlayerChoiceRow(title: "This episode", selected: model.sleepTimer?.mode == .endOfEpisode) {
                model.setSleepTimer(.endOfEpisode)
            }
            ForEach(SleepTimer.episodeChoices, id: \.self) { count in
                PlayerChoiceRow(
                    title: "\(count) episodes",
                    detail: "This one and the next \(count - 1)",
                    selected: model.sleepTimer?.mode == .episodes(count)
                ) { model.setSleepTimer(.episodes(count)) }
            }
        }
        .padding(.top, 8)
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.play(.selection)
            action()
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(.white.opacity(selected ? 0.3 : 0.08), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
