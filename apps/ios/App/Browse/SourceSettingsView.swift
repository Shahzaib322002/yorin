import MangaCore
import SourceRuntime
import SwiftUI

/// A source's settings (`ConfigurableSource`), rendered from what the extension declares.
struct SourceSettingsView: View {
    let sourceID: Int64

    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            if let local = app.source(id: sourceID) as? LocalExtensionSource {
                LocalSourceSettingsView(source: local)
            } else if let source = app.source(id: sourceID), !source.preferenceDefinitions.isEmpty {
                Form {
                    ForEach(source.preferenceDefinitions) { definition in
                        PreferenceRow(definition: definition, store: source.preferences)
                    }
                }
            } else {
                ContentUnavailableView("No settings", systemImage: "gearshape")
            }
        }
        .themedBackground()
        .navigationTitle(app.source(id: sourceID)?.displayName ?? "Settings")
    }
}

struct PreferenceRow: View {
    let definition: SourcePreference
    let store: SourcePreferences
    /// Outside a Form (the source sheet's card): a picker shows its title on the left and a menu on the right,
    /// as it would in a Form, instead of only the menu button.
    var inline = false

    @State private var value: SourcePreferenceValue?

    /// Read up front: a row starts as EmptyView until it has a value, and an EmptyView never
    /// appears, so loading it in onAppear left every row blank.
    init(definition: SourcePreference, store: SourcePreferences, inline: Bool = false) {
        self.definition = definition
        self.store = store
        self.inline = inline
        _value = State(initialValue: store.value(of: definition))
    }

    var body: some View {
        switch (definition, value) {
        case let (.toggle(key, title, summary, _), .bool(current)?):
            Toggle(isOn: Binding(get: { current }, set: { store.set($0, for: key)
                value = .bool($0)
            })) {
                VStack(alignment: .leading) {
                    Text(title)
                    if !summary.isEmpty {
                        Text(summary).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        case let (.list(key, title, entries, _), .string(current)?):
            let picker = Picker(title, selection: Binding(get: { current }, set: { store.set($0, for: key)
                value = .string($0)
            })) {
                ForEach(entries, id: \.value) { Text($0.title).tag($0.value) }
            }
            if inline {
                HStack {
                    Text(title)
                    Spacer()
                    picker.labelsHidden().pickerStyle(.menu)
                }
            } else {
                picker
            }
        case let (.multiSelect(key, title, summary, entries, _), .stringSet(current)?):
            DisclosureGroup {
                ForEach(entries, id: \.value) { entry in
                    Toggle(entry.title, isOn: Binding(
                        get: { current.contains(entry.value) },
                        set: { on in
                            var updated = current
                            if on {
                                updated.insert(entry.value)
                            } else {
                                updated.remove(entry.value)
                            }
                            store.set(updated, for: key)
                            value = .stringSet(updated)
                        }
                    ))
                }
            } label: {
                VStack(alignment: .leading) {
                    Text(title)
                    if !summary.isEmpty {
                        Text(summary).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        case let (.text(key, title, summary, _), .string(current)?):
            VStack(alignment: .leading) {
                TextField(title, text: Binding(get: { current }, set: { store.set($0, for: key)
                    value = .string($0)
                }))
                if !summary.isEmpty {
                    Text(summary).font(.caption).foregroundStyle(.secondary)
                }
            }
        default:
            EmptyView()
        }
    }
}

extension SourcePreference {
    /// A switch or a one-of-many picker: fits on one row of the source sheet's card. Text fields and multi-selects
    /// open on the full settings page.
    var fitsInlineRow: Bool {
        switch self {
        case .toggle, .list: true
        case .multiSelect, .text: false
        }
    }
}
