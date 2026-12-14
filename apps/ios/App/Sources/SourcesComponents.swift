import SwiftUI

// The pieces the Sources page, the Add sheet and the big-repo page share: the card, section labels, the source
// mark with its health dot, kind badges, the Get control and the pick-list checkbox.

extension View {
    /// A card as on the Sources boards: the theme's card colour, corner 16, rows clipped to it.
    func sourcesCard() -> some View {
        modifier(SourcesCardStyle())
    }
}

private struct SourcesCardStyle: ViewModifier {
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .background(
                palette.card(dark: colorScheme == .dark),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// "INSTALLED", "GET MORE": the small spaced caps above a card, with an optional trailing control.
struct SourcesSectionLabel<Trailing: View>: View {
    let title: String
    let trailing: () -> Trailing

    init(_ title: String, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.caption.weight(.semibold))
                .tracking(0.7)
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 20)
        .padding(.top, 22)
        .padding(.bottom, 8)
    }
}

extension SourcesSectionLabel where Trailing == EmptyView {
    init(_ title: String) {
        self.title = title
        trailing = { EmptyView() }
    }
}

/// The hairline between rows of a card.
struct SourcesDivider: View {
    var body: some View {
        Divider().padding(.leading, 66)
    }
}

extension SourceHealthLine.Tone {
    /// The dot on a source's mark.
    var dot: Color {
        switch self {
        case .ok, .update: .green
        case .warn: .orange
        case .bad: .red
        case .quiet: Color.secondary.opacity(0.5)
        }
    }
}

/// A source's icon with its health dot at the corner.
struct SourceMark: View {
    let name: String
    var url: URL?
    var tone: SourceHealthLine.Tone = .quiet
    var showsDot = true

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        SourceIcon(name: name, url: url, size: 40)
            .overlay(alignment: .bottomTrailing) {
                if showsDot {
                    Circle()
                        .fill(tone.dot)
                        .frame(width: 12, height: 12)
                        .overlay(Circle().strokeBorder(palette.card(dark: colorScheme == .dark), lineWidth: 2))
                        .offset(x: 3, y: 3)
                }
            }
            .frame(width: 40, height: 40)
    }
}

/// MANGA, ANIME, NOVEL, ADD-ON, SERVER.
struct SourceKindBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .tracking(0.4)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .accessibilityLabel("\(text.lowercased()) source")
    }
}

/// The meta line of a row: what it is, then its health in words, tinted by the health.
struct SourceMetaLine: View {
    let detail: String
    let health: SourceHealthLine

    @Environment(\.palette) private var palette

    var body: some View {
        let text = [detail, health.text].filter { !$0.isEmpty }.joined(separator: " · ")
        Text(text)
            .font(.caption)
            .foregroundStyle(color)
            .lineLimit(2)
    }

    private var color: Color {
        switch health.tone {
        case .update: palette.readableAccent(on: palette.background)
        case .bad: .red
        case .warn: .orange
        case .ok, .quiet: .secondary
        }
    }
}

/// Get, Update, or the progress of an install, in a row's trailing slot.
struct SourceGetControl: View {
    let state: SourceInstallQueue.State
    var title = "Get"
    let action: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        switch state {
        case .idle, .failed:
            Button(action: action) {
                Text(failed ? "Retry" : title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(palette.onPrimary)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 32)
                    .background(palette.primary, in: Capsule())
            }
            .buttonStyle(.plain)
            .frame(minWidth: 44, minHeight: 44)
            .accessibilityLabel(failed ? "Retry install" : title)
        case .queued:
            Text("Waiting")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        case .working:
            ProgressView().frame(width: 28, height: 28)
        case let .downloading(fraction):
            ZStack {
                Circle().stroke(palette.primary.opacity(0.2), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: max(fraction, 0.03))
                    .stroke(palette.primary, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.15), value: fraction)
            }
            .frame(width: 24, height: 24)
            .accessibilityLabel("Downloading, \(Int(fraction * 100)) percent")
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.title3)
                .foregroundStyle(.green)
                .accessibilityLabel("Installed")
        }
    }

    private var failed: Bool {
        if case .failed = state {
            true
        } else {
            false
        }
    }
}

/// The tick of a pick list.
struct SourceCheckbox: View {
    let on: Bool

    @Environment(\.palette) private var palette

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(on ? palette.primary : Color.clear)
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(on ? palette.primary : Color.secondary.opacity(0.5), lineWidth: 2)
            if on {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(palette.onPrimary)
            }
        }
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)
    }
}

/// A filled capsule button, as the boards' Add and Install buttons.
struct SourcesPrimaryButtonStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.bold))
            .foregroundStyle(palette.onPrimary)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(palette.primary.opacity(enabled ? 1 : 0.4), in: Capsule())
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

/// The quiet second button ("Only add the repo").
struct SourcesSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(Color.primary.opacity(0.08), in: Capsule())
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}
