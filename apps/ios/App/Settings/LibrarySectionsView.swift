import SwiftUI

/// Settings → Library → Library sections: which rows sit above the categories and in what
/// order, each with a small drawing of what it shows, under a live preview of the result.
struct LibrarySectionsView: View {
    @Environment(\.palette) private var palette

    private var store: LibrarySectionsStore {
        .shared
    }

    /// The value shown next to the link to this page.
    static var summary: String {
        let shown = LibrarySectionsStore.shared.visible.count
        return shown == 0 ? "None" : "\(shown) shown"
    }

    var body: some View {
        Form {
            Section {
                LibrarySectionsPreview(sections: store.visible)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
            }
            Section {
                ForEach(store.order) { section in
                    LibrarySectionRow(section: section, isOn: Binding(
                        get: { store.isOn(section) },
                        set: { on in withAnimation(.snappy) { store.set(section, on: on) } }
                    ))
                }
                .onMove { source, destination in
                    withAnimation(.snappy) { store.move(fromOffsets: source, toOffset: destination) }
                }
            } header: {
                Text("Sections")
            } footer: {
                Text("Drag to reorder. While filters are on, only the summary shows.")
            }
            .themedRows()
            Section {
                Picker("Read within", selection: Binding(
                    get: { store.upNextDays },
                    set: { store.upNextDays = $0 }
                )) {
                    ForEach(LibrarySectionsStore.dayChoices, id: \.self) { Text("\($0) days").tag($0) }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Up next")
            } footer: {
                Text("Series count as being read when you read a chapter of them within this time. "
                    + "Series in up next are left out of continue reading.")
            }
            .themedRows()
            Section {
                Button("Restore defaults") { withAnimation(.snappy) { store.resetToDefaults() } }
            }
            .themedRows()
        }
        // Always editable, so the drag handles show without an Edit button.
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Library sections")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
    }
}

/// One section: its drawing, name and explanation, and the switch.
private struct LibrarySectionRow: View {
    let section: LibrarySection
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 12) {
                LibrarySectionIllustration(section: section)
                    .frame(width: 64, height: 44)
                    .opacity(isOn ? 1 : 0.45)
                    .saturation(isOn ? 1 : 0)
                VStack(alignment: .leading, spacing: 2) {
                    Text(section.title).font(.subheadline.weight(.semibold))
                    Text(section.explanation)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

/// A miniature of the top of the library with the chosen sections, then a few covers standing
/// in for the categories.
private struct LibrarySectionsPreview: View {
    let sections: [LibrarySection]

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let card = palette.card(dark: colorScheme == .dark)
        VStack(alignment: .leading, spacing: 10) {
            Text("Library").font(.headline.weight(.bold))
            ForEach(sections) { section in
                LibrarySectionIllustration(section: section, large: true)
                    .frame(height: section == .summary ? 10 : section == .league ? 30 : 58)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.9, anchor: .top).combined(with: .opacity),
                        removal: .opacity
                    ))
            }
            HStack(spacing: 6) {
                ForEach(0 ..< 5, id: \.self) { index in
                    MiniCover(seed: index + 3)
                }
            }
            .frame(height: 50)
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [card.opacity(0), card], startPoint: .top, endPoint: .bottom)
                    .frame(height: 24)
            }
        }
        .padding(14)
        .background(card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(palette.onSurface.opacity(0.08), lineWidth: 1)
        )
        .padding(.horizontal, 40)
        .animation(.snappy(duration: 0.3), value: sections)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview")
        .accessibilityValue(sections.isEmpty ? "No sections" : sections.map(\.title).joined(separator: ", "))
    }
}

/// A drawing of what a section shows, in the theme's colours.
struct LibrarySectionIllustration: View {
    let section: LibrarySection
    var large = false

    @Environment(\.palette) private var palette

    var body: some View {
        switch section {
        case .league:
            Social.features?.leagueSectionIllustration(large: large)
        case .summary:
            HStack(spacing: 4) {
                Capsule().fill(palette.onSurface.opacity(0.35)).frame(width: large ? 46 : 20)
                Circle().fill(palette.onSurface.opacity(0.25)).frame(width: 3, height: 3)
                Capsule().fill(palette.primary.opacity(0.7)).frame(width: large ? 38 : 16)
                Spacer(minLength: 0)
            }
            .frame(height: large ? 6 : 5)
            .frame(maxHeight: .infinity)
        case .continueReading:
            covers { index in
                MiniCover(seed: index)
                    .overlay(alignment: .bottom) {
                        Capsule().fill(.white.opacity(0.35)).frame(height: 2.5)
                            .overlay(alignment: .leading) {
                                GeometryReader { proxy in
                                    Capsule().fill(.white).frame(width: proxy.size.width * [0.7, 0.4, 0.85][index % 3])
                                }
                            }
                            .padding(.horizontal, 3)
                            .padding(.bottom, 3)
                    }
            }
        case .upNext:
            covers { index in
                MiniCover(seed: index + 6)
                    .overlay(alignment: .topLeading) {
                        Circle().fill(palette.primary)
                            .frame(width: large ? 9 : 7, height: large ? 9 : 7)
                            .overlay(Circle().strokeBorder(.white.opacity(0.8), lineWidth: 1))
                            .padding(2)
                    }
            }
        case .queue, .caughtUp, .newChapters, .untouched, .almostFinished:
            covers { index in
                MiniCover(seed: index + (LibrarySection.allCases.firstIndex(of: section) ?? 0))
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: section.systemImage)
                            .font(.system(size: large ? 8 : 6, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(2)
                    }
            }
        }
    }

    private func covers(@ViewBuilder _ cover: @escaping (Int) -> some View) -> some View {
        HStack(spacing: large ? 6 : 3) {
            ForEach(0 ..< (large ? 5 : 3), id: \.self) { cover($0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A stand-in cover: a rounded rectangle in a tint of the theme colour.
private struct MiniCover: View {
    let seed: Int

    @Environment(\.palette) private var palette

    var body: some View {
        let shade = [0.55, 0.3, 0.75, 0.4, 0.65][seed % 5]
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(LinearGradient(
                colors: [palette.primary.opacity(shade), palette.primary.opacity(shade * 0.55)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ))
            .aspectRatio(0.7, contentMode: .fit)
    }
}
