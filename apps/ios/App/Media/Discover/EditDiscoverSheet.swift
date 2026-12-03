import SwiftUI

/// Edit Discover: every row (sources included) with a drag handle and a switch. Changes save at once; Reset puts
/// the default back.
struct EditDiscoverSheet: View {
    let model: DiscoverModel

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            EditDiscoverList(model: model)
                .navigationTitle("Edit Discover")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Reset") { model.preferences.resetLayout() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .presentationDetents([.medium, .large])
        .formSheetSizing()
    }
}

/// The rows themselves, also used by Settings › Watching.
struct EditDiscoverList: View {
    let model: DiscoverModel

    var body: some View {
        let preferences = model.preferences
        List {
            Section {
                ForEach(model.available, id: \.self) { id in
                    Toggle(isOn: Binding {
                        !preferences.hidden.contains(id)
                    } set: { _ in
                        preferences.hidden = DiscoverLayout.toggle(preferences.hidden, id)
                    }) {
                        Text(model.title(id))
                    }
                }
                .onMove { source, destination in
                    preferences.order = DiscoverLayout.move(model.available, from: source, to: destination)
                }
            } footer: {
                Text("Drag to reorder. Hidden rows stay off until you switch them back on.")
            }
            .themedRows()
        }
        .listStyle(.insetGrouped)
        .environment(\.editMode, .constant(.active))
        .themedBackground()
        .accessibilityIdentifier("discover.editSheet")
    }
}

/// Settings › Watching › Edit Discover: the same list, with the installed sources' rows.
struct EditDiscoverPage: View {
    @Environment(AppModel.self) private var app
    @State private var model = DiscoverModel()

    var body: some View {
        EditDiscoverList(model: model)
            .navigationTitle("Edit Discover")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Reset") { model.preferences.resetLayout() }
                }
            }
            .task { await model.syncSources(app: app, loadRows: false) }
    }
}
