import SwiftUI

/// "Shiori is now Yorin": two pages, the new name and icon, then what stays the same. As the
/// Android app's BrandShowcase (build 52). No feature switch: the media one stays with its showcase.
struct BrandShowcaseView: View {
    let notes: ReleaseNotes

    enum Page: Int, CaseIterable, Identifiable {
        case name, same

        var id: Int {
            rawValue
        }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page: Page = .name

    init(notes: ReleaseNotes) {
        self.notes = notes
        #if DEBUG
            // Screenshots: `-uitest-whatsnew-page 1` opens on the second page.
            let arguments = ProcessInfo.processInfo.arguments
            if let index = arguments.firstIndex(of: "-uitest-whatsnew-page"), index + 1 < arguments.count,
               let start = Int(arguments[index + 1]).flatMap(Page.init(rawValue:)) {
                _page = State(initialValue: start)
            }
        #endif
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            TabView(selection: $page) {
                ForEach(Page.allCases) { page in
                    ScrollView {
                        Group {
                            switch page {
                            case .name: BrandNamePage(title: notes.title)
                            case .same: BrandSamePage()
                            }
                        }
                        .frame(maxWidth: 520)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .tag(page)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .animation(reduceMotion ? nil : .smooth, value: page)
            bottomBar
        }
        .background(palette.background.ignoresSafeArea())
        .onChange(of: page) { Haptics.play(.selection) }
    }

    private var topBar: some View {
        HStack {
            Label("What's new", systemImage: "sparkles")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer()
            if page != .same {
                Button("Skip") { dismiss() }
                    .font(.subheadline.weight(.semibold))
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 4)
    }

    private var bottomBar: some View {
        VStack(spacing: 14) {
            HStack(spacing: 7) {
                ForEach(Page.allCases) { dot in
                    Capsule()
                        .fill(dot == page ? palette.primary : Color.primary.opacity(0.18))
                        .frame(width: dot == page ? 22 : 7, height: 7)
                        .animation(reduceMotion ? nil : .snappy, value: page)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Page \(page.rawValue + 1) of \(Page.allCases.count)")
            Button {
                if let next = Page(rawValue: page.rawValue + 1) {
                    withAnimation(reduceMotion ? nil : .smooth) { page = next }
                } else {
                    dismiss()
                }
            } label: {
                Text(page == .same ? "Done" : "Continue")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .contentTransition(.interpolate)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .frame(maxWidth: 520)
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 16)
    }
}

/// Page one: the icon floating in a night sky over a soft glow, the wordmark, how to say it, and the tagline.
private struct BrandNamePage: View {
    let title: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.palette) private var palette
    @State private var floating = false

    var body: some View {
        VStack(spacing: 22) {
            stage
            ShowcaseHeading(
                title: title,
                detail: "A new name and a new icon. 夜輪 joins night and ring: everything you read and watch "
                    + "after dark, in one calm place."
            )
            Text(Brand.tagline)
                .font(.title3.weight(.medium).italic())
                .foregroundStyle(palette.primary)
                .multilineTextAlignment(.center)
        }
        .onChange(of: reduceMotion, initial: true) { _, reduce in
            if reduce {
                floating = false
            } else {
                withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) { floating = true }
            }
        }
    }

    private var stage: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(RadialGradient(
                        colors: [YorinColors.accent.opacity(floating ? 0.42 : 0.2), .clear],
                        center: .center,
                        startRadius: 0,
                        endRadius: 92
                    ))
                    .frame(width: 184, height: 184)
                YorinIcon(size: 112)
                    .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
                    .offset(y: floating ? -4 : 4)
            }
            .frame(height: 176)
            YorinWordmark(color: YorinColors.moon, height: 38)
            Text(Brand.pronunciation)
                .font(.subheadline.weight(.medium))
                .tracking(1)
                .foregroundStyle(YorinColors.moon.opacity(0.7))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
        .background(
            LinearGradient(
                colors: [
                    YorinColors.night,
                    YorinColors.primary,
                    Color(hex: 0x2A2B6E),
                ],
                startPoint: .top,
                endPoint: .bottom
            ),
            in: RoundedRectangle(cornerRadius: 28, style: .continuous)
        )
        .padding(.top, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Brand.brandName), \(Brand.pronunciation)")
    }
}

/// Page two: an update, not a new app; what stays where it was.
private struct BrandSamePage: View {
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    static let kept: [ReleaseNotes.Highlight] = [
        .init(systemImage: "books.vertical.fill", color: .green, title: "Your library and reading history", detail: ""),
        .init(systemImage: "gearshape.fill", color: .gray, title: "Settings, categories and themes", detail: ""),
        .init(systemImage: "arrow.down.circle.fill", color: .blue, title: "Downloads and backups", detail: ""),
        .init(systemImage: "arrow.triangle.2.circlepath", color: .orange, title: "Trackers and sign-ins", detail: ""),
    ]

    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 38, weight: .semibold))
                .foregroundStyle(YorinColors.accent)
                .frame(width: 76, height: 76)
                .background(YorinColors.primary, in: Circle())
                .padding(.top, 20)
                .accessibilityHidden(true)
            ShowcaseHeading(
                title: "Same app, nothing to do",
                detail: "This is an update, not a new app. Everything stays where it was:"
            )
            VStack(alignment: .leading, spacing: 8) {
                VStack(spacing: 0) {
                    ForEach(Array(Self.kept.enumerated()), id: \.offset) { index, item in
                        if index > 0 {
                            Divider().padding(.leading, 58)
                        }
                        HStack(spacing: 14) {
                            SettingsIcon(systemImage: item.systemImage, color: item.color)
                            Text(item.title)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                    }
                }
                .background(
                    palette.card(dark: colorScheme == .dark),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                )
                Text("Updates keep arriving in the app, just as before.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 16)
            }
        }
    }
}
