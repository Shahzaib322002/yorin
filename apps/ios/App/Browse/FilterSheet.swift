import MangaCore
import SwiftUI

/// J2K's `SourceFilterSheet`: Reset and Filter buttons above the source's filters.
struct FilterSheet: View {
    @Binding var filters: [Filter]
    let reset: () -> Void
    let apply: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                ForEach(filters.indices, id: \.self) { index in
                    FilterRow(filter: $filters[index])
                }
            }
            .themedBackground()
            .navigationTitle("Filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset", action: reset)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Filter", action: apply).bold()
                }
            }
        }
    }
}

/// One filter, editable in place. Groups expand into their children.
struct FilterRow: View {
    @Binding var filter: Filter

    var body: some View {
        switch filter {
        case let .header(name):
            Text(name).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
        case .separator:
            Divider()
        case let .select(name, options, state):
            Picker(name, selection: Binding(
                get: { state },
                set: { filter = .select(name: name, options: options, state: $0) }
            )) {
                ForEach(options.indices, id: \.self) { Text(options[$0]).tag($0) }
            }
        case let .text(name, state):
            TextField(name, text: Binding(get: { state }, set: { filter = .text(name: name, state: $0) }))
        case let .checkBox(name, state):
            Toggle(name, isOn: Binding(get: { state }, set: { filter = .checkBox(name: name, state: $0) }))
        case let .triState(name, state):
            TriStateRow(name: name, state: Binding(get: { state }, set: { filter = .triState(name: name, state: $0) }))
        case let .group(name, children):
            DisclosureGroup(name) {
                ForEach(children.indices, id: \.self) { index in
                    FilterRow(filter: Binding(
                        get: { children[index] },
                        set: { newValue in
                            var updated = children
                            updated[index] = newValue
                            filter = .group(name: name, filters: updated)
                        }
                    ))
                }
            }
        case let .sort(name, options, selection):
            DisclosureGroup(name) {
                ForEach(options.indices, id: \.self) { index in
                    SortRow(title: options[index], index: index, selection: selection) {
                        filter = .sort(name: name, options: options, selection: $0)
                    }
                }
            }
        }
    }
}

/// J2K's tri-state checkbox: tap cycles ignore → include → exclude.
private struct TriStateRow: View {
    let name: String
    @Binding var state: Filter.TriState

    @Environment(\.palette) private var palette

    var body: some View {
        Button {
            state = switch state {
            case .ignore: .include
            case .include: .exclude
            case .exclude: .ignore
            }
        } label: {
            HStack {
                Image(systemName: icon)
                    .foregroundStyle(state == .exclude ? .red : state == .include ? palette.primary : .secondary)
                Text(name).foregroundStyle(.primary)
            }
        }
        .accessibilityValue(state == .include ? "Included" : state == .exclude ? "Excluded" : "Ignored")
    }

    private var icon: String {
        switch state {
        case .ignore: "square"
        case .include: "checkmark.square.fill"
        case .exclude: "xmark.square.fill"
        }
    }
}

/// A sort option: tap to select it, tap again to flip the direction, as in J2K.
private struct SortRow: View {
    let title: String
    let index: Int
    let selection: Filter.SortSelection?
    let select: (Filter.SortSelection) -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        Button {
            if let selection, selection.index == index {
                select(.init(index: index, ascending: !selection.ascending))
            } else {
                select(.init(index: index, ascending: false))
            }
        } label: {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                if let selection, selection.index == index {
                    Image(systemName: selection.ascending ? "arrow.up" : "arrow.down")
                        .foregroundStyle(palette.primary)
                }
            }
        }
    }
}
