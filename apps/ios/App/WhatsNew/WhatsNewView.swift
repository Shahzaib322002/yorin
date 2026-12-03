import SwiftUI

extension View {
    /// Shows the "What's new" sheet once after an update, when onboarding has settled.
    func whatsNewSheet() -> some View {
        modifier(WhatsNewPresenter())
    }
}

private struct WhatsNewPresenter: ViewModifier {
    @State private var whatsNew = WhatsNew.shared
    @State private var onboarding = Onboarding.shared

    func body(content: Content) -> some View {
        content
            .onAppear { whatsNew.onboardingChanged(to: onboarding.phase) }
            .onChange(of: onboarding.phase) { _, phase in whatsNew.onboardingChanged(to: phase) }
            .sheet(item: $whatsNew.presented) { notes in
                WhatsNewView(notes: notes).formSheetSizing()
            }
    }
}

/// A release's highlights: the hero symbol and title as the welcome screens, then a card per
/// highlight with its coloured icon, any switches the release offers, and a Done button.
struct WhatsNewView: View {
    let notes: ReleaseNotes

    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false

    var body: some View {
        switch notes.showcase {
        case .media: MediaShowcaseView(notes: notes)
        case .brand: BrandShowcaseView(notes: notes)
        case .accounts: AccountShowcaseView(notes: notes)
        case nil: list
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 24) {
                    header
                    VStack(spacing: 10) {
                        ForEach(Array(notes.highlights.enumerated()), id: \.element.id) { index, highlight in
                            row(highlight)
                                .opacity(revealed || reduceMotion ? 1 : 0)
                                .offset(y: revealed || reduceMotion ? 0 : 12)
                                .animation(
                                    reduceMotion ? nil : .smooth(duration: 0.4).delay(0.05 * Double(index)),
                                    value: revealed
                                )
                        }
                    }
                    if !notes.switches.isEmpty {
                        switches
                    }
                }
                .frame(maxWidth: 520)
                .padding(.horizontal, 20)
                .padding(.top, 28)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            doneButton
        }
        .background(palette.background.ignoresSafeArea())
        .onAppear { revealed = true }
    }

    private var header: some View {
        VStack(spacing: 10) {
            HeroSymbol(systemImage: "sparkles")
            Text("What's new in \(Brand.name)")
                .font(.largeTitle.weight(.bold))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(notes.title)
                .font(.title3.weight(.medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let date = Calendar.current.date(from: notes.date) {
                Text(date, format: .dateTime.month(.wide).year())
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ highlight: ReleaseNotes.Highlight) -> some View {
        HStack(alignment: .top, spacing: 14) {
            SettingsIcon(systemImage: highlight.systemImage, color: highlight.color, size: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(highlight.title).font(.headline)
                Text(highlight.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(
            palette.card(dark: colorScheme == .dark),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .accessibilityElement(children: .combine)
    }

    private var switches: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Turn on or off")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .padding(.leading, 16)
            VStack(spacing: 0) {
                ForEach(notes.switches) { feature in
                    FeatureSwitchRow(feature: feature)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    if feature != notes.switches.last {
                        Divider().padding(.leading, 59)
                    }
                }
            }
            .background(
                palette.card(dark: colorScheme == .dark),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            Text("You can change these later in Settings.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.leading, 16)
        }
    }

    private var doneButton: some View {
        Button {
            dismiss()
        } label: {
            Text("Done")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .frame(maxWidth: 520)
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 16)
        .background(palette.background.ignoresSafeArea())
    }
}

#Preview {
    WhatsNewView(notes: .latest)
}
