import MediaCore
import SwiftUI

/// The picker's filter chips (`docs/stream-picker.md`): quality, language, type and Sub/Dub, each facet shown only
/// when the loaded streams differ in it. One scrolling row.
struct StreamFilterBar: View {
    let facets: StreamPicker.Facets
    @Binding var selection: StreamPicker.Selection
    /// The player's dark glass panel.
    var onDark = false

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(facets.qualities, id: \.self) { value in
                    chip(value.rawValue, on: selection.qualities.contains(value)) {
                        selection.qualities.formSymmetricDifference([value])
                    }
                }
                ForEach(facets.versions, id: \.self) { value in
                    chip(value.rawValue, on: selection.versions.contains(value)) {
                        selection.versions.formSymmetricDifference([value])
                    }
                }
                ForEach(facets.kinds, id: \.self) { value in
                    chip(value.rawValue, on: selection.kinds.contains(value)) {
                        selection.kinds.formSymmetricDifference([value])
                    }
                }
                ForEach(facets.languages, id: \.self) { value in
                    chip(value, on: selection.languages.contains(value)) {
                        selection.languages.formSymmetricDifference([value])
                    }
                }
                if !selection.isEmpty {
                    Button("Clear") { selection = .init() }
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .foregroundStyle(onDark ? .white.opacity(0.8) : .secondary)
                }
            }
            .padding(.vertical, 2)
        }
        .accessibilityIdentifier("streams.filters")
    }

    private func chip(_ title: String, on: Bool, toggle: @escaping () -> Void) -> some View {
        Button {
            Haptics.play(.selection)
            toggle()
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .foregroundStyle(on ? (onDark ? .black : .white) : (onDark ? .white : .primary))
                .background(
                    on ? AnyShapeStyle(onDark ? Color.white : Color.accentColor)
                        : AnyShapeStyle((onDark ? Color.white : Color.primary).opacity(0.1)),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// "Show all N" / "Show fewer" under a group.
struct StreamGroupToggle: View {
    let expanded: Bool
    let count: Int
    var onDark = false
    let toggle: () -> Void

    var body: some View {
        Button(expanded ? "Show fewer" : "Show all \(count)") {
            Haptics.play(.selection)
            toggle()
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(onDark ? .white.opacity(0.85) : .accentColor)
    }
}

/// A group's search field (groups with more than `StreamPicker.searchThreshold` streams, expanded).
struct StreamGroupSearch: View {
    @Binding var query: String
    var onDark = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(onDark ? .white.opacity(0.6) : .secondary)
            TextField("Search these streams", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(onDark ? .white : .primary)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(onDark ? .white.opacity(0.6) : .secondary)
                .accessibilityLabel("Clear search")
            }
        }
        .font(.subheadline)
    }
}

/// Which groups are expanded and what each one's search says, keyed by group name.
struct StreamGroupState {
    var expanded: Set<String> = []
    var queries: [String: String] = [:]

    func isExpanded(_ group: String) -> Bool {
        expanded.contains(group)
    }

    mutating func toggle(_ group: String) {
        expanded.formSymmetricDifference([group])
    }

    func query(_ group: String) -> String {
        queries[group] ?? ""
    }
}
