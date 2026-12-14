import SwiftUI

/// A settings-style row: title and one line of detail on the left, a value or action word on the right. Raised plate,
/// white with dark text while focused (`TVListRowStyle`). Used by Sources, Settings and the servers.
struct TVListRow: View {
    let id: String
    let title: String
    var detail: String?
    var trailing: String?
    var systemImage: String?
    var badge: String?
    /// Focus starts here when the page opens.
    var first = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: TVTheme.space3) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 34, weight: .regular))
                        .frame(width: 48)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: TVTheme.space2) {
                        Text(title).font(TVTheme.Fonts.bodyMedium).lineLimit(1)
                        if let badge {
                            Text(badge)
                                .font(TVTheme.Fonts.captionMedium)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.orange.opacity(0.25)))
                                .foregroundStyle(Color.orange)
                        }
                    }
                    if let detail {
                        Text(detail).font(TVTheme.Fonts.caption).opacity(0.7).lineLimit(1)
                    }
                }
                Spacer(minLength: TVTheme.space3)
                if let trailing {
                    Text(trailing).font(TVTheme.Fonts.bodyMedium).opacity(0.8)
                }
            }
            .padding(.horizontal, TVTheme.space3)
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
        }
        .buttonStyle(TVListRowStyle())
        .tvFocusable(id, first: first)
        .accessibilityElement(children: .combine)
    }
}

/// A row-shaped skeleton while a list loads.
struct TVListRowSkeleton: View {
    var body: some View {
        RoundedRectangle(cornerRadius: TVTheme.cornerRadius)
            .fill(TVTheme.surface)
            .frame(height: 112)
            .tvShimmer()
            .accessibilityHidden(true)
    }
}

/// A line under a group: grey, small.
struct TVNote: View {
    let text: String
    var systemImage: String?

    var body: some View {
        Group {
            if let systemImage {
                Label(text, systemImage: systemImage)
            } else {
                Text(text)
            }
        }
        .font(TVTheme.Fonts.caption)
        .foregroundStyle(TVTheme.secondary)
        .frame(maxWidth: 1300, alignment: .leading)
    }
}

/// An error line with Try again, inside a page.
struct TVInlineError: View {
    let message: String
    var retry: (() -> Void)?

    var body: some View {
        HStack(spacing: TVTheme.space3) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.orange)
            Text(message).font(TVTheme.Fonts.body).foregroundStyle(TVTheme.text).lineLimit(2)
            if let retry {
                Spacer(minLength: TVTheme.space3)
                Button("Try again", action: retry).tvFocusable("inline.retry")
            }
        }
        .padding(TVTheme.space3)
        .background(RoundedRectangle(cornerRadius: TVTheme.cornerRadius).fill(TVTheme.surface))
    }
}

/// A wide list row: raised plate, white with dark text when focused.
struct TVListRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StyleContent(configuration: configuration)
    }

    private struct StyleContent: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label
                .foregroundStyle(focused ? Color.black : TVTheme.text)
                .background(
                    RoundedRectangle(cornerRadius: TVTheme.cornerRadius, style: .continuous)
                        .fill(focused ? Color.white.opacity(0.95) : TVTheme.raised)
                )
                .scaleEffect(focused ? 1.02 : 1)
                .shadow(color: .black.opacity(focused ? 0.4 : 0), radius: 20, y: 10)
                .animation(.easeOut(duration: 0.16), value: focused)
        }
    }
}
