import SwiftUI

/// The chapter sheet's "Scanlators" section, as J2K's filter groups dialog: one checkbox per
/// scanlator in the series; unchecked groups' chapters leave the chapter list.
struct ScanlatorFilterSection: View {
    let scanlators: [String]
    @Binding var excluded: Set<String>

    @Environment(\.palette) private var palette

    var body: some View {
        if !scanlators.isEmpty {
            Section {
                ForEach(scanlators, id: \.self) { scanlator in
                    row(scanlator)
                }
            } header: {
                Text("Scanlators")
            } footer: {
                if !excluded.isEmpty {
                    HStack {
                        Text(Self.hiddenHint(excluded.count { scanlators.contains($0) }))
                        Spacer()
                        Button("Show all") { excluded = [] }
                            .font(.footnote.weight(.semibold))
                            .buttonStyle(.borderless)
                    }
                }
            }
        }
    }

    private func row(_ scanlator: String) -> some View {
        let shown = !excluded.contains(scanlator)
        return Button {
            Haptics.play(.toggle)
            if shown {
                excluded.insert(scanlator)
            } else {
                excluded.remove(scanlator)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: shown ? "checkmark.square.fill" : "square")
                    .font(.title3)
                    .foregroundStyle(shown ? palette.primary : Color.secondary)
                Text(scanlator)
                    .foregroundStyle(Color.primary)
                    .adaptiveLineLimit(2)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(scanlator)
        .accessibilityValue(shown ? "Shown" : "Hidden")
        .accessibilityAddTraits(shown ? [.isButton, .isSelected] : .isButton)
    }

    /// "1 scanlator hidden", "2 scanlators hidden".
    static func hiddenHint(_ count: Int) -> String {
        count == 1 ? "1 scanlator hidden" : "\(count) scanlators hidden"
    }
}
