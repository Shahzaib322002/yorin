import MediaCore
import SwiftUI

/// Settings › Library › Import from trackers: load the lists, preview and pick status lists, import, see results.
struct TrackerImportView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    private let importer = TrackerImporter.shared

    private var trackers: [TrackerID] {
        TrackerImporter.trackers.filter(app.tracking.isLoggedIn)
    }

    var body: some View {
        Form {
            if trackers.isEmpty {
                Section {
                    Text("Log in to AniList, MyAnimeList, Trakt or Simkl in Settings → Tracking to import your lists.")
                        .foregroundStyle(.secondary)
                }
                .themedRows()
            } else {
                controls
            }
            if !importer.errors.isEmpty {
                Section {
                    ForEach(importer.errors, id: \.self) { error in
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red).font(.footnote)
                    }
                }
                .themedRows()
            }
            if importer.phase == .finished {
                results
            }
        }
        .navigationTitle("Import from trackers")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
        .sheet(isPresented: Binding { importer.phase == .preview } set: { shown in
            if !shown, importer.phase == .preview {
                importer.reset()
            }
        }) {
            TrackerImportPreview()
        }
    }

    @ViewBuilder
    private var controls: some View {
        Section {
            switch importer.phase {
            case .loading:
                HStack {
                    ProgressView()
                    Text("Loading \(importer.current)…").foregroundStyle(.secondary)
                }
                Button("Stop", role: .destructive) { importer.cancel() }
            case let .importing(done, total):
                ProgressView(value: Double(done), total: Double(max(total, 1))) {
                    Text("Importing \(done + 1) of \(total)")
                } currentValueLabel: {
                    Text(importer.current).lineLimit(1)
                }
                Button("Stop", role: .destructive) { importer.cancel() }
            default:
                Button("Load my lists", systemImage: "square.and.arrow.down") { importer.load(app: app) }
                    .accessibilityIdentifier("tracker-import-load")
            }
        } header: {
            Text(trackers.map(\.name).joined(separator: ", "))
        } footer: {
            Text("Manga are added from the first source (pinned first) with a matching title, anime from AniList, "
                + "movies and shows from Trakt or Simkl, each in its status category and linked to the tracker. "
                + "Titles already in your library are only linked; nothing is removed. It keeps going while you "
                + "use the app.")
        }
        .themedRows()
    }

    @ViewBuilder
    private var results: some View {
        Section("Done") {
            LabeledContent("Added", value: "\(importer.added.count)")
            LabeledContent("Linked", value: "\(importer.linked.count)")
            LabeledContent("Already in your library", value: "\(importer.alreadyThere)")
            LabeledContent("Not found", value: "\(importer.notFound.count)")
        }
        .themedRows()
        outcomeSection("Not found", importer.notFound, searchable: true)
        outcomeSection("Added", importer.added, searchable: false)
        outcomeSection("Linked", importer.linked, searchable: false)
    }

    @ViewBuilder
    private func outcomeSection(
        _ title: String, _ outcomes: [TrackerImporter.Outcome], searchable: Bool
    ) -> some View {
        if !outcomes.isEmpty {
            Section(title) {
                ForEach(outcomes) { outcome in
                    if searchable {
                        NavigationLink(value: Route.globalSearch(query: outcome.title)) {
                            row(outcome, subtitle: "\(outcome.kind.title) · Search manually")
                        }
                    } else {
                        row(outcome, subtitle: outcome.kind.title)
                    }
                }
            }
            .themedRows()
        }
    }

    private func row(_ outcome: TrackerImporter.Outcome, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(outcome.title).font(.subheadline.weight(.semibold))
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// The preview: counts per kind and status, a toggle per status list.
private struct TrackerImportPreview: View {
    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.dismiss) private var dismiss
    @Bindable private var importer = TrackerImporter.shared

    var body: some View {
        let counts = importer.counts
        NavigationStack {
            Form {
                ForEach(TrackerImport.Kind.allCases, id: \.self) { kind in
                    if let statuses = counts[kind], !statuses.isEmpty {
                        Section(kind.title) {
                            ForEach(TrackerImport.Status.allCases.filter { statuses[$0] != nil }, id: \.self) { status in
                                Toggle(isOn: binding(kind, status)) {
                                    LabeledContent(status.category(for: kind), value: "\(statuses[status] ?? 0)")
                                }
                            }
                        }
                        .themedRows()
                    }
                }
            }
            .themedBackground()
            .navigationTitle("Import from trackers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        importer.reset()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import \(importer.selection.count)") {
                        importer.start(app: app, preferences: preferences)
                    }
                    .disabled(importer.selection.isEmpty)
                    .accessibilityIdentifier("tracker-import-start")
                }
            }
        }
    }

    private func binding(_ kind: TrackerImport.Kind, _ status: TrackerImport.Status) -> Binding<Bool> {
        Binding {
            importer.chosen[kind]?.contains(status) == true
        } set: { on in
            if on {
                importer.chosen[kind, default: []].insert(status)
            } else {
                importer.chosen[kind]?.remove(status)
            }
        }
    }
}
