import SwiftUI

/// The steps of the welcome flow, in order.
enum OnboardingStep: Int, CaseIterable, Identifiable {
    case welcome, theme, sources, library, updates, done

    var id: Int {
        rawValue
    }

    /// The main button's title at the bottom of the step.
    var continueTitle: String {
        switch self {
        case .welcome: "Get started"
        case .done: "Start reading"
        default: "Continue"
        }
    }

    /// Steps that can be passed over with the Skip button.
    var isSkippable: Bool {
        switch self {
        case .theme, .sources, .library, .updates: true
        case .welcome, .done: false
        }
    }
}

extension View {
    /// Lays the welcome flow over the app while it shows, and hides the app from VoiceOver
    /// underneath. Before the first launch is decided, a plain background keeps the library from
    /// flashing up first.
    func onboardingOverlay() -> some View {
        modifier(OnboardingOverlay())
    }
}

private struct OnboardingOverlay: ViewModifier {
    @State private var onboarding = Onboarding.shared
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(onboarding.phase != .hidden)
            .overlay {
                switch onboarding.phase {
                case .undecided:
                    palette.background.ignoresSafeArea()
                case .showing:
                    OnboardingView {
                        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .smooth(duration: 0.45)) {
                            onboarding.finish()
                        }
                    }
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 1.04)))
                case .hidden:
                    EmptyView()
                }
            }
            .animation(.easeInOut(duration: 0.3), value: onboarding.phase)
    }
}

/// The welcome flow: a pager of steps with progress dots, Back and Skip on top and the main
/// button at the bottom.
struct OnboardingView: View {
    let finish: () -> Void

    @State private var step: OnboardingStep = .welcome
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            topBar
            TabView(selection: $step) {
                ForEach(OnboardingStep.allCases) { step in
                    page(step)
                        .tag(step)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            bottomBar
        }
        .background { OnboardingBackground() }
    }

    @ViewBuilder
    private func page(_ step: OnboardingStep) -> some View {
        switch step {
        case .welcome: WelcomeStep(isCurrent: self.step == .welcome)
        case .theme: ThemeStep()
        case .sources: SourcesStep()
        case .library: LibraryStep(startFresh: advance)
        case .updates: UpdatesStep()
        case .done: DoneStep(isCurrent: self.step == .done)
        }
    }

    // MARK: Bars

    private var topBar: some View {
        HStack {
            Button {
                go(to: OnboardingStep(rawValue: step.rawValue - 1))
            } label: {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Back")
            .opacity(step == .welcome ? 0 : 1)
            .disabled(step == .welcome)
            .accessibilityHidden(step == .welcome)
            Spacer()
            ProgressDots(current: step.rawValue, count: OnboardingStep.allCases.count)
            Spacer()
            Button("Skip", action: advance)
                .font(.body.weight(.medium))
                .frame(minWidth: 44, minHeight: 44)
                .opacity(step.isSkippable ? 1 : 0)
                .disabled(!step.isSkippable)
                .accessibilityHint("Skips this step")
                // Invisible on steps that can't be skipped, so not there for VoiceOver either.
                .accessibilityHidden(!step.isSkippable)
        }
        .padding(.horizontal, 12)
        .foregroundStyle(palette.readableAccent(on: palette.background))
    }

    private var bottomBar: some View {
        VStack(spacing: 6) {
            Button {
                if step == .done {
                    finish()
                } else {
                    advance()
                }
            } label: {
                Text(step.continueTitle)
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 30)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.roundedRectangle(radius: 14))
            .controlSize(.large)
            .foregroundStyle(palette.onPrimary)
            if step == .welcome {
                Button(action: finish) {
                    // The frame inside the label, so the whole 44 point row is tappable.
                    Text("Skip setup")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .accessibilityHint("Opens the app with the default settings")
            }
        }
        .frame(maxWidth: 520)
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
        .padding(.top, 8)
    }

    // MARK: Navigation

    private func advance() {
        go(to: OnboardingStep(rawValue: step.rawValue + 1))
    }

    private func go(to next: OnboardingStep?) {
        guard let next else { return }
        if reduceMotion {
            step = next
        } else {
            withAnimation(.snappy(duration: 0.35)) { step = next }
        }
    }
}

/// Dots for the steps, the current one stretched into a capsule in the accent colour.
private struct ProgressDots: View {
    let current: Int
    let count: Int

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0 ..< count, id: \.self) { index in
                Capsule()
                    .fill(index == current ? palette.primary : palette.onSurface.opacity(index < current ? 0.4 : 0.18))
                    .frame(width: index == current ? 22 : 7, height: 7)
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .animation(.snappy(duration: 0.3), value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(current + 1) of \(count)")
    }
}

/// The theme's background with a soft glow of the accent colour at the top.
private struct OnboardingBackground: View {
    @Environment(\.palette) private var palette

    var body: some View {
        palette.background
            .overlay(alignment: .top) {
                RadialGradient(
                    colors: [palette.primary.opacity(0.22), palette.primary.opacity(0)],
                    center: .top,
                    startRadius: 0,
                    endRadius: 420
                )
                .frame(height: 520)
                .offset(y: -120)
            }
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}
