import SwiftUI
import UIKit

// MARK: - Welcome

/// The first step: the app's icon over a fan of covers, its name and tagline, and what it does.
struct WelcomeStep: View {
    let isCurrent: Bool

    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Feature {
        let systemImage: String
        let color: Color
        let title: String
        let detail: String
    }

    private let features = [
        Feature(
            systemImage: "safari.fill",
            color: .blue,
            title: "Every source in one place",
            detail: "Browse and search hundreds of sources at once."
        ),
        Feature(
            systemImage: "books.vertical.fill",
            color: .red,
            title: "A library that keeps up",
            detail: "New chapters arrive on their own, synced with your trackers."
        ),
        Feature(
            systemImage: "book.fill",
            color: .green,
            title: "A reader made for manga",
            detail: "Paged or long strip, right to left or webtoon."
        ),
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 30) {
                WelcomeArt(appeared: appeared, drifting: appeared && isCurrent)
                    .padding(.top, 12)
                VStack(spacing: 6) {
                    Text("Welcome to")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(Brand.name)
                        .font(.system(.largeTitle, design: .rounded).weight(.heavy))
                        .accessibilityAddTraits(.isHeader)
                    Text(Brand.tagline)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                .accessibilityElement(children: .combine)
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared || reduceMotion ? 0 : 14)
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Array(features.enumerated()), id: \.offset) { index, feature in
                        HStack(alignment: .top, spacing: 14) {
                            SettingsIcon(systemImage: feature.systemImage, color: feature.color, size: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(feature.title).font(.headline)
                                Text(feature.detail).font(.subheadline).foregroundStyle(.secondary)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                        .opacity(appeared ? 1 : 0)
                        .offset(y: appeared || reduceMotion ? 0 : 18)
                        .animation(intro.delay(0.35 + Double(index) * 0.12), value: appeared)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .animation(intro.delay(0.15), value: appeared)
        .onAppear {
            if isCurrent {
                appeared = true
            }
        }
        .onChange(of: isCurrent) { _, current in
            if current {
                appeared = true
            }
        }
    }

    private var intro: Animation {
        reduceMotion ? .easeOut(duration: 0.3) : .spring(duration: 0.7, bounce: 0.3)
    }
}

/// The app icon in front of four covers that fan out and drift gently.
private struct WelcomeArt: View {
    let appeared: Bool
    /// The covers drift only while the step is on screen, so the animation stops elsewhere.
    let drifting: Bool

    @ScaledMetric(relativeTo: .largeTitle) private var iconSize: CGFloat = 112
    @State private var floating = false
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Where each cover ends up: its tilt in degrees and its offset at the default icon size.
    private struct Slot {
        let angle: Double
        let x: CGFloat
        let y: CGFloat
    }

    private let fan = [
        Slot(angle: -18, x: -96, y: 14), Slot(angle: -7, x: -48, y: -10),
        Slot(angle: 7, x: 48, y: -10), Slot(angle: 18, x: 96, y: 14),
    ]

    var body: some View {
        ZStack {
            ForEach(Array(fan.enumerated()), id: \.offset) { index, slot in
                CoverSketch(seed: index)
                    .frame(width: iconSize * 0.72, height: iconSize * 1.05)
                    .rotationEffect(.degrees(appeared ? slot.angle : 0))
                    .offset(
                        x: appeared ? slot.x * iconSize / 112 : 0,
                        y: (appeared ? slot.y : 0) + (floating ? (index.isMultiple(of: 2) ? -5 : 5) : 0)
                    )
                    .opacity(appeared ? 1 : 0)
                    .animation(
                        reduceMotion ? .easeOut(duration: 0.3) : .spring(duration: 0.8, bounce: 0.35)
                            .delay(Double(index) * 0.06),
                        value: appeared
                    )
            }
            Image(AppIconOption(alternateName: UIApplication.shared.alternateIconName).previewImage)
                .resizable()
                .frame(width: iconSize, height: iconSize)
                .clipShape(RoundedRectangle(cornerRadius: iconSize * 0.225, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: iconSize * 0.225, style: .continuous)
                        .strokeBorder(.white.opacity(0.15), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.25), radius: 18, y: 10)
                .scaleEffect(appeared || reduceMotion ? 1 : 0.6)
                .opacity(appeared ? 1 : 0)
                .animation(
                    reduceMotion ? .easeOut(duration: 0.3) : .spring(duration: 0.6, bounce: 0.45),
                    value: appeared
                )
        }
        .frame(height: iconSize * 1.6)
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
        .onChange(of: drifting && !reduceMotion, initial: true) { _, drift in
            if drift {
                withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true).delay(0.9)) {
                    floating = true
                }
            } else {
                withAnimation(.easeOut(duration: 0.3)) { floating = false }
            }
        }
    }
}

/// A made-up cover in the theme's colours: a gradient with a title block and a few lines.
private struct CoverSketch: View {
    let seed: Int

    @Environment(\.palette) private var palette

    var body: some View {
        let tones: [Color] = [palette.primary, palette.secondary, palette.primary.opacity(0.75), palette.secondary]
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(LinearGradient(
                colors: [tones[seed % tones.count], tones[(seed + 1) % tones.count].opacity(0.85)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ))
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 4) {
                    Capsule().fill(.white.opacity(0.85)).frame(width: 34, height: 5)
                    Capsule().fill(.white.opacity(0.5)).frame(width: 24, height: 4)
                }
                .padding(9)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(.white.opacity(0.2), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
    }
}

// MARK: - Theme

/// Light, dark or follow the system, and the theme for the mode in use, applied as they're
/// picked.
struct ThemeStep: View {
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        @Bindable var preferences = preferences
        let dark = colorScheme == .dark
        OnboardingPage(
            systemImage: "paintpalette.fill",
            title: "Make it yours",
            message: "Pick a look. It changes right away, and you can switch any time in Settings → Appearance."
        ) {
            VStack(spacing: 20) {
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 10))
                    : AnyLayout(HStackLayout(spacing: 10))
                layout {
                    ForEach(AppPreferences.NightMode.allCases) { mode in
                        ModeTile(mode: mode, selected: preferences.nightMode == mode) {
                            withAnimation(.easeInOut(duration: 0.3)) { preferences.nightMode = mode }
                        }
                    }
                }
                VStack(spacing: 8) {
                    CardHeader(dark ? "Dark theme" : "Light theme", systemImage: dark ? "moon.fill" : "sun.max.fill")
                    ThemeGrid(dark: dark, selection: dark ? $preferences.darkTheme : $preferences.lightTheme)
                        .padding(.horizontal, 4)
                        .themedCard(padding: 12, cornerRadius: 18)
                }
            }
        }
    }
}

/// One of System, Light and Dark, as a tile with its symbol.
private struct ModeTile: View {
    let mode: AppPreferences.NightMode
    let selected: Bool
    let action: () -> Void

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    private var title: String {
        switch mode {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    private var systemImage: String {
        switch mode {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max.fill"
        case .dark: "moon.fill"
        }
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.title2)
                    .symbolEffect(.bounce, value: selected)
                Text(title).font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(selected ? palette.onPrimary : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 76)
            .padding(.vertical, 4)
            .background(
                selected ? AnyShapeStyle(palette.primary.gradient) :
                    AnyShapeStyle(palette.card(dark: colorScheme == .dark)),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Done

/// The last step: what was set up, and the way into the app.
struct DoneStep: View {
    let isCurrent: Bool

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.colorScheme) private var colorScheme
    @State private var lists = AidokuSourceLists.shared
    @State private var libraryCount = 0

    var body: some View {
        OnboardingPage(
            systemImage: "checkmark",
            title: "You're all set",
            message: "Find your next story in Browse, and \(Brand.brandName) keeps your place in every one."
        ) {
            VStack(spacing: 0) {
                row("Theme", value: themeName, systemImage: "paintpalette.fill", color: .blue)
                Divider().padding(.leading, 54)
                row("Source lists", value: "\(sourceListCount)", systemImage: "safari.fill", color: .cyan)
                Divider().padding(.leading, 54)
                row(
                    "Library",
                    value: libraryCount > 0 ? "\(libraryCount) manga" : "Starting fresh",
                    systemImage: "books.vertical.fill",
                    color: .red
                )
                Divider().padding(.leading, 54)
                row(
                    "Updates",
                    value: LibrarySettingsView.intervalTitle(preferences.libraryUpdateInterval),
                    systemImage: "bell.badge.fill",
                    color: .orange
                )
            }
            .themedCard(padding: 4, cornerRadius: 18)
            OnboardingFootnote(text: "Everything here can be changed later in Settings.")
        }
        .task(id: isCurrent) {
            guard isCurrent else { return }
            libraryCount = await (try? app.database.library().count) ?? 0
        }
    }

    private var themeName: String {
        let dark = colorScheme == .dark
        let theme = dark ? preferences.darkTheme : preferences.lightTheme
        return dark ? theme.darkName : theme.lightName
    }

    private var sourceListCount: Int {
        lists.urls.count + preferences.extensionRepositories.count
    }

    private func row(_ title: String, value: String, systemImage: String, color: Color) -> some View {
        HStack(spacing: 14) {
            SettingsIcon(systemImage: systemImage, color: color, size: 28)
            Text(title)
            Spacer(minLength: 8)
            Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}
