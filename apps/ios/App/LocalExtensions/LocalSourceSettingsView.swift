import SourceRuntime
import SwiftUI

/// A Mihon source's own settings, run on this iPhone: the screen the source builds (the host's `preferences`), drawn
/// as Mihon draws it - lists, switches, check boxes, multi-selects, text fields and categories. Each change goes
/// through the source the way Mihon's screen does it (its change listener may refuse a value), and the screen is
/// read again after it, since a source may show, hide or relabel settings in response.
struct LocalSourceSettingsView: View {
    let source: LocalExtensionSource

    @Environment(\.palette) private var palette
    @State private var preferences: [LocalSourcePreference]?
    @State private var loadError: String?
    @State private var refused: String?
    @State private var editing: LocalSourcePreference?
    @State private var text = ""

    var body: some View {
        Group {
            if let preferences {
                if preferences.isEmpty {
                    ContentUnavailableView("No settings", systemImage: "gearshape")
                } else {
                    Form {
                        let loose = preferences.filter { if case .category = $0.kind { false } else { true } }
                        if !loose.isEmpty {
                            Section { ForEach(loose) { row($0) } }
                        }
                        ForEach(preferences) { preference in
                            if case let .category(children) = preference.kind {
                                Section(preference.title) { ForEach(children) { row($0) } }
                            }
                        }
                        Section {
                        } footer: {
                            Text("These settings belong to \(source.info.name) and are kept by the extension on this iPhone.")
                        }
                    }
                    .tint(palette.primary)
                }
            } else if let loadError {
                ContentUnavailableView {
                    Label("Couldn't open the settings", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(loadError)
                } actions: {
                    Button("Try again") { Task { await load() } }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { await load() }
        .alert("Not changed", isPresented: Binding { refused != nil } set: { if !$0 { refused = nil } }) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(refused ?? "")
        }
        .alert(editing?.title ?? "", isPresented: Binding { editing != nil } set: { if !$0 { editing = nil } }) {
            TextField(editing?.title ?? "", text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Save") {
                if let key = editing?.key {
                    set(key, text)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if case let .text(_, _, message?) = editing?.kind {
                Text(message)
            }
        }
    }

    @ViewBuilder
    private func row(_ preference: LocalSourcePreference) -> some View {
        Group {
            switch preference.kind {
            case let .toggle(on):
                Toggle(isOn: Binding(get: { on }, set: { set(preference.key, $0) })) {
                    labels(preference.title, summary(preference, nil))
                }
            case let .list(entries, values, value):
                Picker(selection: Binding(get: { value ?? "" }, set: { set(preference.key, $0) })) {
                    ForEach(Array(zip(entries, values)), id: \.1) { Text($0.0).tag($0.1) }
                } label: {
                    labels(preference.title, summary(preference, value.flatMap { values.firstIndex(of: $0) }.map { entries[$0] }))
                }
                .pickerStyle(.navigationLink)
            case let .multiSelect(entries, values, selected):
                NavigationLink {
                    Form {
                        ForEach(Array(zip(entries, values)), id: \.1) { entry, value in
                            Toggle(entry, isOn: Binding(get: { selected.contains(value) }, set: { on in
                                var next = selected
                                if on { next.insert(value) } else { next.remove(value) }
                                set(preference.key, values.filter(next.contains))
                            }))
                        }
                    }
                    .tint(palette.primary)
                    .navigationTitle(preference.title)
                } label: {
                    let chosen = zip(entries, values).filter { selected.contains($0.1) }.map(\.0)
                    labels(preference.title, summary(preference, chosen.isEmpty ? "None" : chosen.joined(separator: ", ")))
                }
            case let .text(value, _, _):
                Button {
                    text = value
                    editing = preference
                } label: {
                    HStack {
                        labels(preference.title, summary(preference, value.isEmpty ? nil : value))
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            case .info, .category:
                labels(preference.title, preference.summary)
            }
        }
        .disabled(!preference.enabled)
    }

    private func labels(_ title: String, _ summary: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let summary, !summary.isEmpty {
                Text(summary).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// Mihon's summaries: "%s" stands for the current value; with no summary, the value itself.
    private func summary(_ preference: LocalSourcePreference, _ current: String?) -> String? {
        guard let summary = preference.summary, !summary.isEmpty else { return current }
        return summary.replacingOccurrences(of: "%s", with: current ?? "")
    }

    private func load() async {
        loadError = nil
        do {
            preferences = try await source.loadPreferences()
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func set(_ key: String, _ value: any Sendable) {
        Task {
            do {
                let (screen, accepted) = try await source.setPreference(key: key, value: value)
                preferences = screen
                if !accepted {
                    refused = "\(source.info.name) didn't accept that value."
                }
            } catch {
                refused = error.localizedDescription
            }
        }
    }
}
