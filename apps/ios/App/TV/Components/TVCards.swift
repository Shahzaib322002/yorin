import SwiftUI

/// One entry of a card's long-press menu.
struct TVCardAction: Identifiable {
    let id = UUID()
    let title: String
    let systemImage: String
    var destructive = false
    let run: @MainActor () -> Void
}

/// The accent progress bar along the bottom edge of a card.
struct TVProgressBar: View {
    let value: Double
    @Environment(\.tvAccent) private var accent

    var body: some View {
        Capsule()
            .fill(Color.black.opacity(0.55))
            .frame(height: 8)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule().fill(accent).frame(width: max(8, proxy.size.width * min(1, max(0, value))))
                }
            }
            .padding(.horizontal, TVTheme.space2)
            .padding(.bottom, TVTheme.space2)
    }
}

/// The two lines under a card: title, then the caption. Shown only while the card has focus, as tvOS does; the
/// space is always reserved so rows do not jump.
struct TVCardCaption: View {
    let item: TVItem
    let width: CGFloat
    let focused: Bool
    /// Stills (Continue watching, episodes) always show their labels, in the secondary colour.
    var always = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.title)
                .font(TVTheme.Fonts.captionMedium)
                .foregroundStyle(always && !focused ? TVTheme.secondary : TVTheme.text)
                .lineLimit(1)
                .truncationMode(.tail)
            Text(item.caption ?? item.factsLine)
                .font(TVTheme.Fonts.caption)
                .foregroundStyle(TVTheme.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(width: width, height: 64, alignment: .topLeading)
        .opacity(focused || always ? 1 : 0)
        .animation(.easeOut(duration: 0.18), value: focused)
        .accessibilityHidden(true)
    }
}

/// The card plate shared by posters and stills: the image, the resume bar, and the title when there is no image.
private struct TVCardFace: View {
    let item: TVItem
    let url: String?
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        ZStack(alignment: .bottom) {
            TVRemoteImage(url: url, width: width, height: height, referer: item.posterReferer)
            if url == nil {
                Text(item.title)
                    .font(TVTheme.Fonts.bodyMedium)
                    .foregroundStyle(TVTheme.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
                    .padding(TVTheme.space3)
                    .frame(width: width, height: height)
            }
            if let progress = item.progress, progress > 0, progress < 1 {
                TVProgressBar(value: progress)
            }
            if item.watched {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(TVTheme.text, Color.black.opacity(0.6))
                    .padding(TVTheme.space2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .accessibilityLabel("Watched")
            }
        }
        .frame(width: width, height: height)
    }
}

/// A 300 × 450 poster. `.card` gives the system lift, parallax and shadow.
struct TVPosterCard: View {
    let item: TVItem
    let rowKey: String
    var actions: [TVCardAction] = []

    @Environment(\.tvOpen) private var open
    @Environment(\.tvPlay) private var play

    var body: some View {
        let focusID = "\(rowKey)/\(item.id)"
        VStack(alignment: .leading, spacing: TVTheme.space2) {
            Button { open(item) } label: {
                TVCardFace(item: item, url: item.poster, width: TVTheme.posterWidth, height: TVTheme.posterHeight)
            }
            .buttonStyle(.card)
            .buttonBorderShape(.roundedRectangle(radius: TVTheme.cornerRadius))
            .tvFocusable(focusID)
            .onPlayPauseCommand { play(item) }
            .contextMenu { TVCardMenu(actions: actions) }
            TVFocusReader(id: focusID) { focused in
                TVCardCaption(item: item, width: TVTheme.posterWidth, focused: focused)
            }
        }
        .frame(width: TVTheme.posterWidth)
        .accessibilityElement(children: .contain)
    }
}

/// A 512 × 288 still: Continue watching, library rows with a backdrop, and episodes.
struct TVStillCard: View {
    let item: TVItem
    let rowKey: String
    var actions: [TVCardAction] = []
    /// Resumes straight away (Continue watching) instead of opening the page.
    var resumes = false

    @Environment(\.tvOpen) private var open
    @Environment(\.tvPlay) private var play

    var body: some View {
        let focusID = "\(rowKey)/\(item.id)"
        VStack(alignment: .leading, spacing: TVTheme.space2) {
            Button {
                if resumes {
                    play(item)
                } else {
                    open(item)
                }
            } label: {
                TVCardFace(item: item, url: item.still, width: TVTheme.stillWidth, height: TVTheme.stillHeight)
            }
            .buttonStyle(.card)
            .buttonBorderShape(.roundedRectangle(radius: TVTheme.cornerRadius))
            .tvFocusable(focusID)
            .onPlayPauseCommand { play(item) }
            .contextMenu { TVCardMenu(actions: actions) }
            TVFocusReader(id: focusID) { focused in
                TVCardCaption(item: item, width: TVTheme.stillWidth, focused: focused, always: true)
            }
        }
        .frame(width: TVTheme.stillWidth)
        .accessibilityElement(children: .contain)
    }
}

private struct TVCardMenu: View {
    let actions: [TVCardAction]

    var body: some View {
        ForEach(actions) { action in
            Button(role: action.destructive ? .destructive : nil) {
                action.run()
            } label: {
                Label(action.title, systemImage: action.systemImage)
            }
        }
    }
}

/// A round cast photo with the name and role under it.
struct TVCastCard: View {
    let member: TVCastMember
    let rowKey: String

    var body: some View {
        let focusID = "\(rowKey)/\(member.id)"
        VStack(spacing: TVTheme.space2) {
            Button {} label: {
                ZStack {
                    TVTheme.raised
                    if member.image == nil {
                        Text(member.initials)
                            .font(TVTheme.Fonts.headline)
                            .foregroundStyle(TVTheme.secondary)
                    }
                    TVRemoteImage(
                        url: member.image,
                        width: TVTheme.castSize,
                        height: TVTheme.castSize,
                        placeholder: .clear
                    )
                }
                .frame(width: TVTheme.castSize, height: TVTheme.castSize)
                .clipShape(Circle())
            }
            .buttonStyle(.card)
            .buttonBorderShape(.circle)
            .tvFocusable(focusID)
            VStack(spacing: 4) {
                Text(member.name)
                    .font(TVTheme.Fonts.captionMedium)
                    .foregroundStyle(TVTheme.text)
                    .lineLimit(1)
                if let role = member.role {
                    Text(role)
                        .font(TVTheme.Fonts.caption)
                        .foregroundStyle(TVTheme.secondary)
                        .lineLimit(1)
                }
            }
            .frame(width: TVTheme.castSize + 60)
        }
        .frame(width: TVTheme.castSize)
    }
}

/// A person on the title page's Cast row.
struct TVCastMember: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    var role: String?
    var image: String?

    var initials: String {
        name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()
    }
}
