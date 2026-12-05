import SwiftUI

/// One episode on the show page: the 16:9 still (dimmed with a check once watched, progress along its foot),
/// `E5 · Title`, a quiet line with the Filler tag, length or time left, the air date and rating when those options
/// are on, and the download button (a dim arrow until something happens).
struct MediaEpisodeRow: View {
    let row: ShowEpisode
    var fallbackArt: String?
    var showAirDate = false
    var showRating = true
    /// While selecting episodes: whether this one is ticked (nil: not selecting).
    var selected: Bool?
    var download: () -> Void = {}
    var chooseDownloadSource: (() -> Void)?

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 14) {
            if let selected {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? palette.primary : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            MediaStill(url: row.still ?? fallbackArt, seed: row.title, cornerRadius: 8)
                .frame(width: 128)
                .opacity(row.episode.seen ? 0.5 : 1)
                .overlay(alignment: .bottom) {
                    if row.progress > 0 {
                        MediaProgressBar(value: row.progress, tint: palette.primary, height: 3)
                            .padding(.horizontal, 6)
                            .padding(.bottom, 5)
                    }
                }
                .overlay {
                    if row.episode.seen {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title2)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.black.opacity(0.55), .white)
                    }
                }
            VStack(alignment: .leading, spacing: 4) {
                Text(row.heading)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(row.episode.seen ? .secondary : .primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if row.episode.filler || detail != nil || shownRating != nil {
                    HStack(spacing: 6) {
                        if row.episode.filler {
                            FillerTag()
                        }
                        if let shownRating {
                            HStack(spacing: 3) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.yellow)
                                Text(String(format: "%.1f", shownRating))
                                    .font(.caption.weight(.semibold))
                                    .monospacedDigit()
                            }
                        }
                        if let detail {
                            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            }
            Spacer(minLength: 4)
            MediaEpisodeDownloadButton(
                episodeID: row.episode.id,
                start: download,
                chooseSource: chooseDownloadSource
            )
        }
        .padding(.leading, 20)
        .padding(.trailing, 10)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel)
        .accessibilityAddTraits(selected == true ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(selected == nil ? "Plays the episode" : "Selects the episode")
    }

    /// `26 min · Sep 29, 2023 · ★ 8.3`; time left instead of the length once started.
    private var detail: String? {
        var parts: [String] = []
        if row.durationMs > 0 {
            if row.episode.positionMs > 0, !row.episode.seen,
               let left = MediaTimeText.left(row.durationMs - row.episode.positionMs) {
                parts.append(left)
            } else {
                parts.append("\(max(1, row.durationMs / 60000)) min")
            }
        }
        if showAirDate, let date = row.airDate {
            parts.append(date.formatted(.dateTime.month(.abbreviated).day().year()))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The episode's score, drawn as a yellow star before the quiet line; nil when unknown or switched off.
    private var shownRating: Double? {
        showRating ? row.rating : nil
    }

    private var spokenLabel: String {
        AccessibilityText.join([
            row.heading.replacingOccurrences(of: "·", with: " "),
            row.episode.filler ? "Filler" : nil,
            shownRating.map { String(format: "rated %.1f", $0) },
            detail,
            row.episode.seen ? "Watched" : nil,
        ])
    }
}

/// The orange "Filler" capsule.
struct FillerTag: View {
    var body: some View {
        Text("Filler")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.orange, in: Capsule())
    }
}

/// An episode in the grid: its number on a translucent square, dimmed with a check once watched, an orange dot for
/// filler and progress along the foot.
struct MediaEpisodeTile: View {
    let row: ShowEpisode

    @Environment(\.palette) private var palette

    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(.primary.opacity(0.07))
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                Text(numberText)
                    .font(.body.weight(.semibold).monospacedDigit())
                    .minimumScaleFactor(0.6)
                    .opacity(row.episode.seen ? 0.4 : 1)
            }
            .overlay(alignment: .topTrailing) {
                if row.episode.seen {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .padding(6)
                } else if row.episode.filler {
                    Circle().fill(.orange).frame(width: 6, height: 6).padding(7)
                }
            }
            .overlay(alignment: .bottom) {
                if row.progress > 0 {
                    MediaProgressBar(value: row.progress, tint: palette.primary, height: 3)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 6)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(AccessibilityText.join([
                "Episode \(numberText)",
                row.episode.filler ? "Filler" : nil,
                row.episode.seen ? "Watched" : nil,
            ]))
            .accessibilityAddTraits(.isButton)
    }

    private var numberText: String {
        String(row.episode.numberLabel.dropFirst())
    }
}

/// A button revealed behind a swiped row.
struct MediaSwipeAction {
    let title: String
    let systemImage: String
    let tint: Color
    let action: () -> Void
}

/// Swipe actions for rows that live in a ScrollView (where `.swipeActions` doesn't work): drag right for the
/// leading action, left for the trailing one. A short swipe reveals the button, a long one runs it straight away.
/// Vertical drags are left to the scroll view. Both actions are also accessibility actions.
struct MediaSwipeRow<Content: View>: View {
    let leading: MediaSwipeAction
    let trailing: MediaSwipeAction
    let onTap: () -> Void
    @ViewBuilder let content: Content

    @State private var offset: CGFloat = 0
    @State private var settled: CGFloat = 0
    @State private var horizontal: Bool?
    @State private var armed = false

    private static var reveal: CGFloat {
        84
    }

    private static var fullSwipe: CGFloat {
        150
    }

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                if offset > 0 {
                    button(leading, width: offset, alignment: .leading)
                }
                Spacer(minLength: 0)
                if offset < 0 {
                    button(trailing, width: -offset, alignment: .trailing)
                }
            }
            content
                .background(Color.clear.contentShape(Rectangle()))
                .offset(x: offset)
                .onTapGesture {
                    if settled != 0 {
                        close()
                    } else {
                        onTap()
                    }
                }
        }
        .clipped()
        .simultaneousGesture(drag)
        .accessibilityAction(named: leading.title, leading.action)
        .accessibilityAction(named: trailing.title, trailing.action)
    }

    private func button(_ swipe: MediaSwipeAction, width: CGFloat, alignment: Alignment) -> some View {
        Button {
            close()
            swipe.action()
        } label: {
            VStack(spacing: 4) {
                Image(systemName: swipe.systemImage).font(.title3)
                Text(swipe.title).font(.caption2.weight(.semibold)).lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(width: max(width, 1), alignment: alignment == .leading ? .trailing : .leading)
            .frame(maxHeight: .infinity)
            .background(swipe.tint)
        }
        .buttonStyle(.plain)
        .accessibilityHidden(true)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 18, coordinateSpace: .local)
            .onChanged { value in
                if horizontal == nil {
                    horizontal = abs(value.translation.width) > abs(value.translation.height) * 1.5
                }
                guard horizontal == true else { return }
                offset = settled + value.translation.width
                let pastFull = abs(offset) > Self.fullSwipe
                if pastFull != armed {
                    armed = pastFull
                    Haptics.play(.selection)
                }
            }
            .onEnded { _ in
                defer {
                    horizontal = nil
                    armed = false
                }
                guard horizontal == true else { return }
                if offset > Self.fullSwipe {
                    close()
                    leading.action()
                } else if offset < -Self.fullSwipe {
                    close()
                    trailing.action()
                } else if abs(offset) > Self.reveal / 2 {
                    settle(offset > 0 ? Self.reveal : -Self.reveal)
                } else {
                    close()
                }
            }
    }

    private func settle(_ value: CGFloat) {
        withAnimation(.spring(duration: 0.25)) {
            offset = value
            settled = value
        }
    }

    private func close() {
        settle(0)
    }
}
