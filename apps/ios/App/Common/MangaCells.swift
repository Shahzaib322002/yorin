import SwiftUI

/// The badges J2K draws on a cover's top-left corner, as separate capsules with a soft shadow
/// so they stay legible over light and dark covers alike.
struct CoverBadges: View {
    var unread: Int = 0
    var showUnread: UnreadBadge = .hidden
    var downloaded: Int = 0
    /// Chapters of this manga are on disk, when the count is not known (J2K's download badge).
    var downloadedMark = false
    /// A manga from the local source (J2K's "Local" badge).
    var local = false
    var inLibrary = false
    /// The language of the title's source ("EN"), when the library shows it.
    var language: String?
    /// The tracker status, on library covers.
    var status: TrackStatusBadge?
    /// Not read for a while with chapters left (the library's stalled series).
    var stalled = false

    @Environment(\.palette) private var palette

    var isEmpty: Bool {
        !inLibrary && !local && downloaded == 0 && !downloadedMark && (showUnread == .hidden || unread == 0)
            && status == nil && !stalled && language == nil
    }

    /// The cover's VoiceOver label with these badges: "Berserk, 12 unread, downloaded".
    func spokenLabel(title: String) -> String {
        AccessibilityText.join([
            AccessibilityText.cover(
                title: title,
                unread: unread,
                showUnread: showUnread != .hidden,
                downloaded: downloaded,
                downloadedMark: downloadedMark,
                local: local,
                inLibrary: inLibrary
            ),
            status?.title,
            stalled ? "Stalled" : nil,
            language.map { "Language \($0)" },
        ])
    }

    var body: some View {
        HStack(spacing: 3) {
            if let status {
                Image(systemName: status.systemImage)
                    .font(.system(size: 8, weight: .heavy))
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(status.color.opacity(0.9), in: Circle())
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                    .accessibilityLabel(status.title)
            }
            if stalled {
                Image(systemName: "moon.zzz.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.95))
                    .frame(width: 18, height: 18)
                    .background(Self.neutral, in: Circle())
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                    .accessibilityLabel("Stalled")
            }
            if inLibrary {
                capsule(background: palette.primary, foreground: palette.onPrimary) { Text("In library") }
            }
            if let language {
                capsule(background: Self.neutral, foreground: .white) { Text(language) }
                    .accessibilityLabel("Language \(language)")
            }
            if local {
                capsule(background: Self.neutral, foreground: .white) {
                    Image(systemName: "folder.fill").imageScale(.small)
                }
                .accessibilityLabel("Local")
            }
            if downloaded > 0 || downloadedMark {
                capsule(background: Self.neutral, foreground: .white) {
                    HStack(spacing: 2) {
                        Image(systemName: "arrow.down").imageScale(.small)
                        if downloaded > 0 {
                            Text("\(downloaded)")
                        }
                    }
                }
                .accessibilityLabel(downloaded > 0 ? "\(downloaded) downloaded" : "Downloaded")
            }
            switch showUnread {
            case .count where unread > 0:
                capsule(background: palette.primary, foreground: palette.onPrimary) {
                    Text("\(unread)").numericTransition(unread)
                }
                .accessibilityLabel("\(unread) unread")
            case .dot where unread > 0:
                Circle()
                    .fill(palette.primary)
                    .frame(width: 10, height: 10)
                    .overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: 1.5))
                    .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
                    .padding(3)
                    .accessibilityLabel("Unread")
            default:
                EmptyView()
            }
        }
        .padding(5)
    }

    /// A dark, slightly see-through fill for badges that are not the theme colour.
    private static let neutral = Color.black.opacity(0.62)

    private func capsule(
        background: Color,
        foreground: Color,
        @ViewBuilder content: () -> some View
    ) -> some View {
        content()
            .font(.caption2.weight(.bold).monospacedDigit())
            .foregroundStyle(foreground)
            .padding(.horizontal, 6)
            .frame(minWidth: 20, minHeight: 18)
            .background(background, in: Capsule())
            .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
    }
}

extension View {
    /// A cover's frame: a hairline edge so covers with light or dark borders stay distinct from
    /// the page in every theme, and a soft drop shadow, stronger on dark themes where it has to
    /// read against a dark page.
    func coverFrame(cornerRadius: CGFloat = 8) -> some View {
        modifier(CoverFrame(cornerRadius: cornerRadius))
    }
}

private struct CoverFrame: ViewModifier {
    let cornerRadius: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.4 : 0.14), radius: 4, y: 2)
    }
}

/// A manga in a grid, in one of J2K's grid layouts: compact puts the title over the cover on a
/// dark gradient, comfortable under it, and cover only leaves it out.
struct MangaGridCell: View {
    let title: String
    let coverURL: String?
    var referer: String?
    var layout: LibraryLayout = .comfortableGrid
    var badges = CoverBadges()
    /// Dims the cover, as J2K does for manga already in the library while browsing.
    var dimmed = false

    private static let radius: CGFloat = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverImage(url: coverURL, referer: referer, cornerRadius: Self.radius)
                .opacity(dimmed ? 0.45 : 1)
                .overlay(alignment: .bottomLeading) {
                    if layout == .compactGrid {
                        compactTitle
                    }
                }
                .overlay(alignment: .topLeading) { badges }
                .coverFrame(cornerRadius: Self.radius)
            if layout == .comfortableGrid {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(2, reservesSpace: true)
                    .padding(.horizontal, 2)
            }
        }
        .contentShape(Rectangle())
        .cardHoverEffect(cornerRadius: Self.radius)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(badges.spokenLabel(title: title))
    }

    private var compactTitle: some View {
        CompactCoverTitle(title: title, radius: Self.radius)
    }
}

/// The title over the foot of a cover on a dark gradient, as the compact grid draws it.
struct CompactCoverTitle: View {
    let title: String
    var radius: CGFloat = 8

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 7)
            .padding(.bottom, 6)
            .padding(.top, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black.opacity(0.55), location: 0.5),
                        .init(color: .black.opacity(0.8), location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .clipShape(UnevenRoundedRectangle(
                bottomLeadingRadius: radius,
                bottomTrailingRadius: radius,
                style: .continuous
            ))
    }
}

/// A manga as a list row, as J2K's list layout.
struct MangaListRow: View {
    let title: String
    let coverURL: String?
    var referer: String?
    var subtitle: String?
    var badges = CoverBadges()

    var body: some View {
        HStack(spacing: 12) {
            CoverImage(url: coverURL, referer: referer, cornerRadius: 6)
                .frame(width: 44)
                .coverFrame(cornerRadius: 6)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).adaptiveLineLimit(2)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).adaptiveLineLimit(1)
                }
            }
            Spacer()
            badges
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AccessibilityText.join([badges.spokenLabel(title: title), subtitle]))
    }
}

/// Grid columns for J2K's grid size setting (1 = default; bigger means larger covers).
/// Adaptive cover columns: as many as fit, so the grid follows the window as it resizes. iPads
/// use somewhat larger covers.
@MainActor
func gridColumns(size: Double, width: CGFloat = 120, spacing: CGFloat = 10) -> [GridItem] {
    let minimum = width * AdaptiveLayout.coverScale * max(0.5, min(size, 3))
    return [GridItem(.adaptive(minimum: minimum), spacing: spacing, alignment: .top)]
}
