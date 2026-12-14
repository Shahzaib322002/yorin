import SwiftUI

/// When the media onboarding sheet and the mode chip's coach mark show. Pure, for tests.
struct MediaOnboardingRules {
    var featureEnabled = true
    var mode: MediaMode
    var onboarded: Bool
    var coachShown = false
    /// The first-launch welcome screens are done.
    var welcomeHidden = true
    var whatsNewShowing = false
    var sheetShowing = false
    var isTesting = false

    /// The first time the user is in Anime or Movies & TV, once nothing else is up (welcome screens, What's new).
    var showsSheet: Bool {
        featureEnabled && mode.isMedia && !onboarded && welcomeHidden && !whatsNewShowing && !isTesting
    }

    /// Once nothing else is on screen: What's new seen, and the onboarding done when in a media mode.
    var showsCoach: Bool {
        featureEnabled && !coachShown && welcomeHidden && !whatsNewShowing && !sheetShowing && !isTesting
            && (!mode.isMedia || onboarded)
    }
}

extension View {
    /// The media onboarding sheet (after What's new) and the one-time coach mark under the mode chip.
    func mediaOnboarding() -> some View {
        modifier(MediaOnboardingPresenter())
    }
}

private struct MediaOnboardingPresenter: ViewModifier {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var sheetMode: MediaMode?
    @State private var showingExtensions = false
    @State private var extensionsSegment: MediaSourcesSectionPage.Segment = .sources
    @State private var coach = false
    private var modes = MediaModeStore.shared
    private var whatsNew = WhatsNew.shared
    private var onboarding = Onboarding.shared
    private var preferences = DiscoverPreferences.shared

    private static var forced: Bool {
        ProcessInfo.processInfo.arguments.contains("-show-media-onboarding")
    }

    /// `-show-media-onboarding` (screenshots) shows the sheet once per launch.
    @MainActor private static var forcedShown = false

    private static var forcedCoach: Bool {
        ProcessInfo.processInfo.arguments.contains("-show-mode-coach")
    }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topLeading) {
                if coach, !AdaptiveLayout.isPadRegular(sizeClass) {
                    ModeChipCoach { dismissCoach() }
                        .transition(.opacity)
                }
            }
            .sheet(item: $sheetMode, onDismiss: sheetDismissed) { mode in
                MediaOnboardingSheet(mode: mode) { action in
                    sheetMode = nil
                    perform(action, mode: mode)
                }
                .formSheetSizing()
            }
            .sheet(isPresented: $showingExtensions) {
                RoutedStack {
                    SettingsSourcesPage(jump: extensionsSegment == .sources ? .anime : .moviesTV, showsDone: true)
                }
            }
            .task(id: trigger) {
                try? await Task.sleep(for: .milliseconds(600))
                evaluate()
            }
    }

    /// Changes that can make the sheet or the coach due.
    private var trigger: String {
        "\(modes.mode.rawValue)-\(modes.featureEnabled)-\(whatsNew.presented == nil)-\(onboarding.phase == .hidden)"
    }

    private func evaluate() {
        let rules = MediaOnboardingRules(
            featureEnabled: modes.featureEnabled,
            mode: modes.mode,
            onboarded: preferences.onboarded,
            coachShown: preferences.chipCoachShown,
            welcomeHidden: onboarding.phase == .hidden,
            whatsNewShowing: whatsNew.presented != nil,
            sheetShowing: sheetMode != nil,
            isTesting: Onboarding.Launch.current.isTesting
        )
        let forcedNow = Self.forced && !Self.forcedShown
        if sheetMode == nil, forcedNow || rules.showsSheet {
            Self.forcedShown = true
            sheetMode = modes.mode.isMedia ? modes.mode : .anime
            return
        }
        if rules.showsCoach || (Self.forcedCoach && sheetMode == nil), !coach {
            withAnimation(.smooth) { coach = true }
        }
    }

    private func sheetDismissed() {
        preferences.onboarded = true
        evaluate()
    }

    private func dismissCoach() {
        preferences.chipCoachShown = true
        withAnimation(.smooth) { coach = false }
    }

    private func perform(_ action: MediaOnboardingSheet.Action, mode: MediaMode) {
        preferences.onboarded = true
        switch action {
        case .skip:
            break
        case .getSources:
            extensionsSegment = mode == .moviesTV ? .addons : .sources
            Task {
                try? await Task.sleep(for: .milliseconds(450))
                showingExtensions = true
            }
        case .trackLibrary:
            MediaTabSwitch.request(.library)
            Task {
                try? await Task.sleep(for: .milliseconds(300))
                MediaTabSwitch.shared.requestedRoute = .trackLibrary(nil)
            }
        case .startWatching:
            preferences.browseSegment = 0
            MediaTabSwitch.request(.browse)
        }
    }
}

/// The one-time dark tip under the mode chip. Tapping it, outside it, or the chip dismisses it for good.
private struct ModeChipCoach: View {
    let dismiss: () -> Void

    /// The modes that are on: Manga always; Anime and Movies & TV with media; Novels when it is on.
    static var modesTip: String {
        let modes = MediaModeStore.shared
        var names = ["Manga"]
        if modes.featureEnabled {
            names += ["Anime", "Movies & TV"]
        }
        if modes.novelsEnabled {
            names.append("Books")
        }
        let list = names.count > 1
            ? names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1] : names[0]
        return "Tap to move between \(list)."
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.001)
                .ignoresSafeArea()
                .onTapGesture(perform: dismiss)
            VStack(alignment: .leading, spacing: 0) {
                Triangle()
                    .fill(Color.black.opacity(0.88))
                    .frame(width: 18, height: 9)
                    .padding(.leading, 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Switch modes here").font(.subheadline.weight(.semibold))
                    Text(Self.modesTip).font(.footnote).opacity(0.85)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .frame(maxWidth: 280, alignment: .leading)
                .background(Color.black.opacity(0.88), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .padding(.leading, 12)
            .padding(.top, 50)
            .onTapGesture(perform: dismiss)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Dismisses the tip")
            .accessibilityIdentifier("media.coach")
        }
    }
}

private struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}
