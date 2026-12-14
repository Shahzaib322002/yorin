import MangaData
import NovelCore
import Observation
import SwiftUI

@MainActor
@Observable
final class BookPublicationModel {
    enum Detail: Equatable {
        case loading
        case ready
        case failed(String)
    }

    enum Adding: Equatable {
        case idle
        case working
        case failed(String)
    }

    let context: BookCatalogContext
    private(set) var entry: BookEntry
    private(set) var detail = Detail.ready
    private(set) var adding = Adding.idle
    /// The library entry of this book, when it is already there.
    private(set) var novelID: Int64?

    init(entry: BookEntry, context: BookCatalogContext) {
        self.entry = entry
        self.context = context
        if entry.publication == nil {
            detail = .loading
        }
    }

    /// The file that would be downloaded and its format.
    var choice: (acquisition: Opds.Acquisition, format: Opds.BookFormat)? {
        entry.publication.flatMap { Opds.pickAcquisition($0.acquisitions) }
    }

    func load(app: AppModel) async {
        if let number = entry.gutenbergNumber, entry.publication == nil {
            await loadGutenberg(number)
        }
        novelID = try? await app.database.novel(sourceID: context.sourceID, url: entry.id)?.id
    }

    private func loadGutenberg(_ number: Int) async {
        detail = .loading
        do {
            let feed = try await context.client.feed(Gutenberg.detailURL(number: number))
            guard let publication = feed.publications.first else {
                detail = .failed("Project Gutenberg has no downloadable file for this book.")
                return
            }
            entry.publication = publication
            entry.summary = publication.summary.flatMap(Gutenberg.summary(of:)) ?? entry.summary
            if !publication.authors.isEmpty {
                entry.authors = publication.authors.map(Gutenberg.displayName)
            }
            detail = .ready
        } catch {
            detail = .failed(BookCatalogError.from(error).localizedDescription)
        }
    }

    func add(app: AppModel) async {
        guard let choice, adding != .working else { return }
        adding = .working
        do {
            let imported = try await BookImport.add(entry: entry, choice: choice, context: context, app: app)
            novelID = imported.novelID
            adding = .idle
            MediaModeStore.shared.libraryChanged()
        } catch {
            adding = .failed(BookCatalogError.from(error).localizedDescription)
        }
    }
}

/// Downloads a catalog book's file and imports it (an EPUB or a PDF) with the catalog as its origin.
enum BookImport {
    @MainActor
    static func add(
        entry: BookEntry,
        choice: (acquisition: Opds.Acquisition, format: Opds.BookFormat),
        context: BookCatalogContext,
        app: AppModel
    ) async throws -> NovelImporter.Imported {
        let data = try await context.client.download(choice.acquisition.href)
        let origin = NovelImporter.Origin(
            sourceID: context.sourceID,
            url: entry.id,
            title: entry.title,
            author: entry.authors.isEmpty ? nil : entry.authors.joined(separator: ", "),
            summary: entry.summary,
            coverURL: context.isGutenberg ? entry.cover : nil
        )
        return switch choice.format {
        case .epub:
            try await NovelImporter.importEPUB(
                data: data,
                fallbackTitle: entry.title,
                database: app.database,
                books: app.novels.books,
                origin: origin
            )
        case .pdf:
            try await NovelImporter.importPDF(
                data: data,
                fallbackTitle: entry.title,
                database: app.database,
                books: app.novels.books,
                origin: origin
            )
        }
    }
}

/// A book of a catalog: cover, title, authors, summary, and Add to library (the EPUB, else the PDF).
struct BookPublicationSheet: View {
    let context: BookCatalogContext
    @State private var model: BookPublicationModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.navigate) private var navigate

    init(entry: BookEntry, context: BookCatalogContext) {
        self.context = context
        _model = State(initialValue: BookPublicationModel(entry: entry, context: context))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    actions
                    if let summary = model.entry.summary {
                        Text(summary)
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if case let .failed(message) = model.detail {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    Text("From \(context.name)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(20)
            }
            .themedBackground()
            .navigationTitle("Book")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await model.load(app: app) }
        }
        .presentationDetents([.medium, .large])
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            BookCoverImage(
                url: model.entry.cover ?? model.entry.thumbnail,
                title: model.entry.title,
                client: context.client
            )
            .frame(width: 110)
            VStack(alignment: .leading, spacing: 6) {
                Text(model.entry.title)
                    .font(.system(.title3, design: .serif, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if !model.entry.authorLine.isEmpty {
                    Text(model.entry.authorLine).font(.subheadline).foregroundStyle(.secondary)
                }
                formatLabel
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var formatLabel: some View {
        switch model.detail {
        case .loading:
            ProgressView().controlSize(.small)
        case .failed:
            EmptyView()
        case .ready:
            if let format = model.choice?.format {
                Text(format == .epub ? "EPUB" : "PDF")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.novelsAccent.opacity(0.22), in: Capsule())
            } else {
                Text("No EPUB or PDF to download")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func accentLabel(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color.novelsAccent, in: Capsule())
            .foregroundStyle(Color.novelsOnAccent)
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let id = model.novelID {
                Button {
                    dismiss()
                    navigate(.novel(id: id))
                } label: {
                    accentLabel { Label("Open", systemImage: "book.fill") }
                }
                .buttonStyle(.plain)
                Label("In your library", systemImage: "checkmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Button {
                    Task { await model.add(app: app) }
                } label: {
                    if model.adding == .working {
                        accentLabel {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("Downloading…")
                            }
                        }
                    } else {
                        accentLabel { Label("Add to library", systemImage: "plus") }
                    }
                }
                .buttonStyle(.plain)
                .opacity(model.choice == nil ? 0.5 : 1)
                .disabled(model.choice == nil || model.adding == .working)
            }
            if case let .failed(message) = model.adding {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
    }
}
