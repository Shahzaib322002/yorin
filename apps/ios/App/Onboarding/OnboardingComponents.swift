import SwiftUI

/// One step's layout: a big symbol, a title and a sentence, then the step's controls. Scrolls
/// when Dynamic Type makes it taller than the screen.
struct OnboardingPage<Content: View>: View {
    let systemImage: String
    let title: String
    let message: String
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                VStack(spacing: 18) {
                    HeroSymbol(systemImage: systemImage)
                    VStack(spacing: 8) {
                        Text(title)
                            .font(.largeTitle.weight(.bold))
                            .accessibilityAddTraits(.isHeader)
                        Text(message)
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                }
                content
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, 24)
            .padding(.top, 16)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
    }
}

/// A big SF Symbol on a disc of the accent colour, bouncing once when it first shows.
struct HeroSymbol: View {
    let systemImage: String

    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 92
    @State private var bounce = false
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(palette.onPrimary)
            .symbolEffect(.bounce, value: bounce)
            .frame(width: size, height: size)
            .background(palette.primary.gradient, in: Circle())
            .background(Circle().fill(palette.primary.opacity(0.18)).padding(-12))
            .shadow(color: palette.primary.opacity(0.35), radius: 16, y: 8)
            .padding(12)
            .accessibilityHidden(true)
            .onAppear {
                guard !reduceMotion else { return }
                Task {
                    try? await Task.sleep(for: .milliseconds(250))
                    bounce.toggle()
                }
            }
    }
}

/// A tappable card with an icon, a title and a line of detail, and a trailing state: a check
/// when it is on, a chevron or a spinner otherwise.
struct OnboardingChoice: View {
    enum Accessory {
        case none, chevron, checked, unchecked, working
    }

    let title: String
    let detail: String
    let systemImage: String
    var color: Color?
    var accessory: Accessory = .chevron
    let action: () -> Void

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                SettingsIcon(systemImage: systemImage, color: color ?? palette.primary, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline).foregroundStyle(.primary)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                accessoryView.accessibilityHidden(accessory != .working)
            }
            .padding(16)
            .background(
                palette.card(dark: colorScheme == .dark),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(accessory == .checked ? palette.primary : .clear, lineWidth: 2)
            )
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(PressableCardStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(accessory == .checked ? .isSelected : [])
    }

    @ViewBuilder
    private var accessoryView: some View {
        switch accessory {
        case .none:
            EmptyView()
        case .chevron:
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        case .checked:
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .symbolRenderingMode(.palette)
                .foregroundStyle(palette.onPrimary, palette.primary)
                .transition(.scale.combined(with: .opacity))
        case .unchecked:
            Image(systemName: "plus.circle").font(.title2).foregroundStyle(palette.primary)
        case .working:
            ProgressView()
        }
    }
}

/// Cards shrink a little while pressed.
private struct PressableCardStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
    }
}

/// A short line under a group of cards.
struct OnboardingFootnote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
    }
}
