import MangaData
import SwiftUI

extension View {
    /// Presents `check`'s duplicate warning when it has one. `migrated` runs with the new
    /// manga's ID after the user migrated the library entry onto it from the dialog.
    func duplicateDialog(
        _ check: DuplicateCheck,
        migrated: @escaping @MainActor (Int64) -> Void = { _ in }
    ) -> some View {
        modifier(DuplicateDialog(check: check, migrated: migrated))
    }
}

private struct DuplicateDialog: ViewModifier {
    @Bindable var check: DuplicateCheck
    let migrated: @MainActor (Int64) -> Void

    @Environment(\.navigate) private var navigate
    /// What the chosen action does once the sheet is gone: another sheet (categories) or a
    /// push cannot start while it is still dismissing.
    @State private var afterDismiss: (@MainActor () -> Void)?

    func body(content: Content) -> some View {
        content.sheet(item: $check.pending, onDismiss: {
            let action = afterDismiss
            afterDismiss = nil
            action?()
        }, content: { pending in
            DuplicateMangaSheet(pending: pending) { choice in
                switch choice {
                case .cancel: afterDismiss = nil
                case .addAnyway: afterDismiss = pending.proceed
                case let .show(id): afterDismiss = { navigate(.manga(id: id)) }
                case let .migrated(id): afterDismiss = { migrated(id) }
                }
                check.pending = nil
            }
            .presentationDetents([.medium, .large])
            .formSheetSizing()
        })
    }
}

/// J2K's "You have an entry in your library with the same name" dialog: the matches with
/// cover and source, then Add anyway, Migrate, Show entry or Cancel.
private struct DuplicateMangaSheet: View {
    enum Choice {
        case cancel, addAnyway
        case show(Int64)
        case migrated(Int64)
    }

    let pending: DuplicateCheck.Pending
    let finish: (Choice) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @State private var migratingFrom: MangaRecord?
    @State private var chapters = MigrationChapterModel()
    @State private var working = false
    @State private var error: String?

    var body: some View {
        if let migratingFrom {
            MigrationConfirmSheet(
                from: migratingFrom,
                to: pending.manga,
                current: chapters.current,
                target: chapters.candidates[pending.manga.id ?? 0],
                confirm: { options, replace in
                    Task { await migrate(from: migratingFrom, options: options, replace: replace) }
                },
                back: { self.migratingFrom = nil }
            )
            .disabled(working)
            .overlay {
                if working {
                    ProgressView("Migrating…")
                        .padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .task {
                await chapters.loadCurrent(migratingFrom, app: app)
                await chapters.load(BrowseItem(manga: pending.manga), sourceID: pending.manga.source, app: app)
            }
        } else {
            matchList
        }
    }

    private var matchList: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(pending.matches) { match in
                        matchRow(match)
                    }
                } header: {
                    Text(pending.matches.count == 1
                        ? "You have an entry in your library with the same name"
                        : "You have entries in your library with the same name")
                        .textCase(nil)
                } footer: {
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
                .themedRows()
                Section {
                    Button {
                        finish(.addAnyway)
                    } label: {
                        Label("Add anyway", systemImage: "heart")
                    }
                }
                .themedRows()
            }
            .themedBackground()
            .navigationTitle("Already in library?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { finish(.cancel) }
                }
            }
        }
    }

    private func matchRow(_ match: DuplicateCheck.Match) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            MangaListRow(
                title: match.manga.displayTitle,
                coverURL: match.manga.coverURL,
                referer: app.referer(sourceID: match.manga.source),
                subtitle: match.sourceName
            )
            HStack(spacing: 10) {
                Button("Show entry", systemImage: "book") { finish(.show(match.id)) }
                Button("Migrate", systemImage: "arrow.left.arrow.right") { migratingFrom = match.manga }
                    .disabled(app.catalog(id: pending.manga.source) == nil)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(palette.primary)
        }
        .padding(.vertical, 4)
    }

    private func migrate(from old: MangaRecord, options: MigrationOptions, replace: Bool) async {
        working = true
        defer { working = false }
        do {
            if let id = try await MigrationRunner.migrate(
                from: old,
                to: pending.manga,
                options: options,
                replace: replace,
                app: app
            ) {
                finish(.migrated(id))
            }
        } catch {
            self.error = error.localizedDescription
            migratingFrom = nil
        }
    }
}
