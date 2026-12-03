import MangaData
import SwiftUI

extension Palette {
    /// The fill of the details page's cards (chapter list, header buttons): near white on light
    /// themes, as Settings' cells, and a lifted, slightly tinted surface on dark ones.
    func card(dark: Bool) -> Color {
        dark
            ? background.blended(with: .white, ratio: 0.07).blended(with: primary, ratio: 0.05)
            : background.blended(with: .white, ratio: 0.75)
    }

    /// The primary colour when it reads as text on `fill`, otherwise the plain text colour. Some
    /// themes' accents (Teal, Lime, Yin) are too close to their own backgrounds for small text.
    func readableAccent(on fill: Color) -> Color {
        primary.contrastRatio(with: fill) >= 3 ? primary : onSurface
    }
}

extension Color {
    /// WCAG contrast ratio between two opaque colours, from 1 to 21.
    func contrastRatio(with other: Color) -> Double {
        let lhs = luminance
        let rhs = other.luminance
        return (max(lhs, rhs) + 0.05) / (min(lhs, rhs) + 0.05)
    }

    private var luminance: Double {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let linear = [red, green, blue].map { value in
            let value = Double(value)
            return value <= 0.039_28 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }
}

/// A chapter row, as J2K's `ChapterHolder`: the name (bold while unread, dimmed once read), a
/// bookmark mark, then upload date, reading progress and scanlator underneath, and the
/// download button on the trailing side.
struct ChapterRow: View {
    let chapter: ChapterRecord
    let title: String
    let selecting: Bool
    let selected: Bool
    let download: DownloadIndicator
    /// The text colour for accents on the row's card.
    let accent: Color
    let downloadTapped: () -> Void

    @Environment(AppPreferences.self) private var preferences
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            if selecting {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? palette.primary : Color.secondary)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if chapter.bookmark {
                        Image(systemName: "bookmark.fill")
                            .font(.caption)
                            .foregroundStyle(accent)
                    }
                    Text(title)
                        .font(.subheadline.weight(chapter.read ? .regular : .semibold))
                        .foregroundStyle(chapter.read ? Color.secondary : Color.primary)
                        .adaptiveLineLimit(1)
                }
                details
            }
            Spacer(minLength: 4)
            if !selecting {
                DownloadButton(state: download, action: downloadTapped)
                    // The row's custom actions offer it to VoiceOver.
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 1)
        .frame(minHeight: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    /// What VoiceOver says for the row, read state included as the row only dims read chapters.
    var spokenLabel: String {
        AccessibilityText.chapter(
            title: title,
            read: chapter.read,
            bookmarked: chapter.bookmark,
            details: detailParts.map(\.text),
            download: download
        )
    }

    /// The date, progress and scanlator as one run of text, so it wraps at large text sizes.
    @ViewBuilder
    private var details: some View {
        let parts = detailParts
        if !parts.isEmpty {
            parts.enumerated().reduce(Text("")) { line, element in
                let (index, part) = element
                let separator = index > 0 ? Text("  •  ").foregroundStyle(.tertiary) : Text("")
                let text = Text(part.text)
                    .fontWeight(part.highlighted ? .semibold : .regular)
                    .foregroundStyle(part.highlighted ? accent : Color.secondary)
                return line + separator + text
            }
            .font(.caption)
            .adaptiveLineLimit(1)
            .opacity(chapter.read ? 0.75 : 1)
        }
    }

    /// J2K's chapter statuses: date, then pages left on a started chapter, then scanlator.
    private var detailParts: [(text: String, highlighted: Bool)] {
        var parts: [(String, Bool)] = []
        if chapter.dateUpload > 0 {
            let date = Date(timeIntervalSince1970: Double(chapter.dateUpload) / 1000)
            parts.append((formattedDate(date, pattern: preferences.dateFormat), false))
        }
        if let progress = ChapterRow.progress(chapter) {
            parts.append((progress, true))
        }
        // How long it should take at the reader's own pace ("~6 min"), unread chapters only.
        if !chapter.read, let id = chapter.id, let estimate = ReadingPaceStore.shared.chapterLabels[id] {
            parts.append((estimate, false))
        }
        if let scanlator = chapter.scanlator, !scanlator.isEmpty {
            parts.append((scanlator, false))
        }
        return parts
    }

    /// "12 pages left" or "Page 5" on a started, unread chapter, as J2K's chapter holder.
    static func progress(_ chapter: ChapterRecord) -> String? {
        guard !chapter.read, chapter.lastPageRead > 0 else { return nil }
        switch chapter.pagesLeft {
        case 1: return "1 page left"
        case let left where left > 1: return "\(left) pages left"
        default: return "Page \(chapter.lastPageRead + 1)"
        }
    }
}

/// The chapter list's section header: the count, how many are unread and downloaded, and the
/// quick sort menu and filter sheet buttons.
struct ChapterSectionHeader: View {
    let total: Int
    let shown: Int
    let unread: Int
    let downloaded: Int
    let refreshing: Bool
    let flags: ChapterFlags
    /// How many scanlators the series hides, for the "2 scanlators hidden" hint.
    let hiddenScanlators: Int
    let card: Color
    let setFlags: (ChapterFlags) -> Void
    let showOptions: () -> Void

    @Environment(\.palette) private var palette

    private var filtered: Bool {
        flags.unreadFilter != .all || flags.bookmarkedFilter != .all || hiddenScanlators > 0
    }

    var body: some View {
        // The buttons go under the count at accessibility text sizes.
        AdaptiveStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(shown == total ? "\(total) chapters" : "\(shown) of \(total) chapters")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Color.primary)
                    .numericTransition(shown)
                    .accessibilityAddTraits(.isHeader)
                if total > 0 || hiddenScanlators > 0 {
                    Text(summary).font(.footnote).foregroundStyle(Color.secondary)
                        .numericTransition(unread)
                }
            }
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                buttons
            }
        }
        .textCase(nil)
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private var buttons: some View {
        if refreshing {
            ProgressView().controlSize(.small)
        }
        sortMenu
        Button(action: showOptions) {
            circleIcon("line.3.horizontal.decrease", active: filtered)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(filtered ? "Sort and filter chapters, filtered" : "Sort and filter chapters")
    }

    private var summary: String {
        // Everything can be hidden by the scanlator filter, leaving only its hint.
        var parts = total == 0 ? [] : [unread == 0 ? "All read" : "\(unread) unread"]
        if downloaded > 0 {
            parts.append("\(downloaded) downloaded")
        }
        if hiddenScanlators > 0 {
            parts.append(ScanlatorFilterSection.hiddenHint(hiddenScanlators))
        }
        return parts.joined(separator: " · ")
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort by", selection: binding(\.sorting)) {
                Label("By source", systemImage: "list.number").tag(ChapterFlags.Sorting.source)
                Label("By chapter number", systemImage: "number").tag(ChapterFlags.Sorting.number)
                Label("By upload date", systemImage: "calendar").tag(ChapterFlags.Sorting.uploadDate)
            }
            Picker("Order", selection: binding(\.sortDescending)) {
                Label("Newest first", systemImage: "arrow.down").tag(true)
                Label("Oldest first", systemImage: "arrow.up").tag(false)
            }
        } label: {
            circleIcon("arrow.up.arrow.down", active: false)
        }
        .accessibilityLabel("Sort chapters")
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<ChapterFlags, Value>) -> Binding<Value> {
        Binding {
            flags[keyPath: keyPath]
        } set: { value in
            var updated = flags
            updated[keyPath: keyPath] = value
            setFlags(updated)
        }
    }

    private func circleIcon(_ name: String, active: Bool) -> some View {
        Image(systemName: name)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(active ? palette.onPrimary : palette.readableAccent(on: card))
            .frame(width: 32, height: 32)
            .background(active ? palette.primary : card, in: Circle())
            .contentShape(Circle())
    }
}

/// The "Start reading" / "Continue reading" button floating over the chapter list, as J2K's
/// extended FAB.
struct ReadButton: View {
    let started: Bool
    let chapterTitle: String
    let progress: String?
    let action: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "play.fill")
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 30, height: 30)
                    .background(palette.onPrimary.opacity(0.2), in: Circle())
                VStack(alignment: .leading, spacing: 0) {
                    Text(started ? "Continue reading" : "Start reading")
                        .font(.caption.weight(.medium))
                        .opacity(0.85)
                    Text([chapterTitle, progress].compactMap(\.self).joined(separator: " · "))
                        .font(.subheadline.weight(.bold))
                        .adaptiveLineLimit(1)
                }
            }
            .padding(.leading, 8)
            .padding(.trailing, 20)
            .padding(.vertical, 7)
            .foregroundStyle(palette.onPrimary)
            .background(palette.primary, in: Capsule())
            .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
            .contentShape(.hoverEffect, Capsule())
            .hoverEffect(.lift)
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("\(started ? "Continue reading" : "Start reading") \(chapterTitle)")
        // It floats over the chapter list, so it stops growing before it covers it; a long
        // press shows it enlarged.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityShowsLargeContentViewer {
            Label("\(started ? "Continue reading" : "Start reading") \(chapterTitle)", systemImage: "play.fill")
        }
    }
}

/// Shrinks a little while pressed, as iOS' prominent buttons.
struct PressableStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}

/// A chapter's download state, as J2K's download button shows it.
enum DownloadIndicator: Equatable {
    case none, queued, failed, downloaded
    case downloading(Double)
}

/// J2K's per-chapter download button: download, queued, a progress ring with a stop mark
/// (as the App Store's), done or failed.
struct DownloadButton: View {
    let state: DownloadIndicator
    let action: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        Button(action: action) {
            Group {
                switch state {
                case .none:
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 22))
                        .foregroundStyle(palette.onSurface.opacity(0.4))
                case .queued:
                    ProgressView().controlSize(.small)
                case let .downloading(progress):
                    ZStack {
                        Circle().stroke(palette.primary.opacity(0.2), lineWidth: 2.5)
                        Circle()
                            .trim(from: 0, to: max(progress, 0.04))
                            .stroke(palette.primary, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.easeOut(duration: 0.25), value: progress)
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(palette.primary)
                            .frame(width: 7, height: 7)
                    }
                    .frame(width: 20, height: 20)
                case .downloaded:
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(palette.primary)
                case .failed:
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(.red)
                }
            }
            .frame(width: 36, height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityHint(state == .downloaded ? "Deletes the download" : "")
    }

    private var accessibilityTitle: String {
        switch state {
        case .none: "Download"
        case .queued: "Queued, cancel download"
        case .downloading: "Downloading, cancel download"
        case .downloaded: "Downloaded"
        case .failed: "Download failed, retry"
        }
    }
}
