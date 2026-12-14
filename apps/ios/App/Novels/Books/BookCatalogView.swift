import MangaData
import NovelCore
import SwiftUI
import UIKit

/// A catalog cover: loaded through the catalog's client, so a server that wants a sign-in for its images gets it
/// (on its own origin only). Cached in memory.
struct BookCoverImage: View {
    let url: String?
    let title: String
    let client: BookCatalogClient

    @State private var image: UIImage?

    private nonisolated(unsafe) static let cache = NSCache<NSString, UIImage>()

    var body: some View {
        Color.novelsAccent.opacity(0.16)
            .aspectRatio(2 / 3, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "book.closed.fill")
                        .foregroundStyle(Color.novelsAccent.opacity(0.7))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5))
            .task(id: url) {
                guard let url else { return }
                if let cached = Self.cache.object(forKey: url as NSString) {
                    image = cached
                    return
                }
                guard let (data, _) = try? await client.data(url, paced: false),
                      let decoded = UIImage(data: data) else { return }
                Self.cache.setObject(decoded, forKey: url as NSString)
                image = decoded
            }
            .accessibilityHidden(true)
    }
}

/// A catalog page: its navigation links and books, search, paging, and every state (loading, empty, sign-in
/// refused, offline, failed). The first page of a server or of Project Gutenberg is the root and holds the search.
struct BookCatalogView: View {
    let context: BookCatalogContext
    let isRoot: Bool
    @State private var model: BookCatalogModel
    @State private var picked: BookEntry?
    @State private var editing: BookServer?
    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @Environment(\.dismiss) private var dismiss

    init(context: BookCatalogContext, startURL: String? = nil, title: String, isRoot: Bool = false) {
        self.context = context
        self.isRoot = isRoot
        _model = State(initialValue: BookCatalogModel(
            context: context,
            startURL: startURL ?? context.startURL,
            title: title
        ))
    }

    var body: some View {
        content
            .navigationTitle(model.title.isEmpty ? context.name : model.title)
            .navigationBarTitleDisplayMode(.inline)
            .themedBackground()
            .modifier(BookSearchModifier(enabled: isRoot, model: model))
            .task { await model.loadIfNeeded() }
            .refreshable { await model.reload() }
            .navigationDestination(for: BookFeedPage.self) { page in
                BookCatalogView(context: context, startURL: page.url, title: page.title)
            }
            .sheet(item: $picked) { entry in
                BookPublicationSheet(entry: entry, context: context)
            }
            .sheet(item: $editing) { server in
                BookServerSheet(editing: server) { Task { await model.reload() } }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .loading:
            List {
                ForEach(0 ..< 8, id: \.self) { _ in
                    BookRow(
                        entry: BookEntry(publication: Opds.Publication(
                            id: nil,
                            title: "Placeholder book title",
                            authors: ["An author"],
                            acquisitions: []
                        )),
                        client: context.client
                    )
                    .redacted(reason: .placeholder)
                }
            }
            .listStyle(.plain)
            .scrollDisabled(true)
            .accessibilityLabel("Loading")
        case let .failed(error):
            failure(error)
        case .loaded:
            if model.isEmpty {
                ContentUnavailableView {
                    Label(
                        model.searched == nil ? "Nothing here" : "No results",
                        systemImage: model.searched == nil ? "books.vertical" : "magnifyingglass"
                    )
                } description: {
                    Text(model.searched.map { "No book matches \"\($0)\"." } ?? "This list is empty.")
                } actions: {
                    if isRoot, !context.isGutenberg {
                        ServerRemoveRow(
                            target: ServerRemovalTarget(kind: .book(context.sourceID), name: context.name)
                        ) { dismiss() }
                    }
                }
            } else {
                list
            }
        }
    }

    private func failure(_ error: BookCatalogError) -> some View {
        ContentUnavailableView {
            switch error {
            case .unauthorized: Label("Sign-in needed", systemImage: "lock.fill")
            case .offline: Label("You're offline", systemImage: "wifi.slash")
            default: Label("Couldn't load", systemImage: "exclamationmark.triangle")
            }
        } description: {
            Text(error.localizedDescription)
        } actions: {
            if error == .unauthorized, let server = app.novels.servers.server(context.sourceID) {
                Button("Edit server") { editing = server }
                    .buttonStyle(.borderedProminent)
                    .frame(minHeight: 44)
            }
            if error == .unauthorized {
                Button("Retry") { Task { await model.reload() } }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
            } else {
                Button("Retry") { Task { await model.reload() } }
                    .buttonStyle(.borderedProminent)
                    .frame(minHeight: 44)
            }
            if isRoot, !context.isGutenberg {
                ServerRemoveRow(target: ServerRemovalTarget(kind: .book(context.sourceID), name: context.name)) {
                    dismiss()
                }
            }
        }
    }

    private var list: some View {
        List {
            ForEach(model.sections) { section in
                Section {
                    ForEach(section.navigation, id: \.self) { link in
                        NavigationLink(value: BookFeedPage(url: link.href, title: link.title)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(link.title).font(.body)
                                if let summary = link.summary {
                                    Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                            .frame(minHeight: 44, alignment: .leading)
                        }
                    }
                    ForEach(section.entries) { entry in
                        Button {
                            picked = entry
                        } label: {
                            BookRow(entry: entry, client: context.client)
                        }
                        .buttonStyle(.plain)
                        .onAppear {
                            if section.id == -1, entry.id == section.entries.last?.id {
                                Task { await model.loadMore() }
                            }
                        }
                    }
                    if let href = section.href, let title = section.title {
                        NavigationLink(value: BookFeedPage(url: href, title: title)) {
                            Text("More").foregroundStyle(Color.novelsAccentText).frame(minHeight: 44)
                        }
                    }
                } header: {
                    if let title = section.title {
                        Text(title)
                    }
                }
                .themedRows()
            }
            if model.loadingMore {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
                .listRowBackground(Color.clear)
            }
            if isRoot, !context.isGutenberg {
                ServerRemoveRow(target: ServerRemovalTarget(kind: .book(context.sourceID), name: context.name)) {
                    dismiss()
                }
                .serverRemoveListRow()
            }
        }
        .listStyle(.insetGrouped)
    }
}

private struct BookSearchModifier: ViewModifier {
    let enabled: Bool
    let model: BookCatalogModel

    func body(content: Content) -> some View {
        if enabled, model.canSearch {
            @Bindable var model = model
            content
                .searchable(text: $model.query, prompt: "Search books")
                .onSubmit(of: .search) { Task { await model.submitSearch() } }
                .onChange(of: model.query) { _, text in
                    if text.isEmpty {
                        Task { await model.clearSearch() }
                    }
                }
        } else {
            content
        }
    }
}

/// A book in a list: cover, title, authors.
struct BookRow: View {
    let entry: BookEntry
    let client: BookCatalogClient

    var body: some View {
        HStack(spacing: 12) {
            BookCoverImage(url: entry.thumbnail ?? entry.cover, title: entry.title, client: client)
                .frame(width: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(.body.weight(.medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if !entry.authorLine.isEmpty {
                    Text(entry.authorLine).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 66)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A saved server's catalog, or "removed" when the server is gone.
struct BookServerPage: View {
    let sourceID: Int64
    @Environment(AppModel.self) private var app

    var body: some View {
        if let server = app.novels.servers.server(sourceID) {
            BookCatalogView(
                context: BookCatalogContext(
                    sourceID: server.sourceID,
                    name: server.name,
                    client: app.novels.servers.client(for: server),
                    isGutenberg: false
                ),
                title: server.name,
                isRoot: true
            )
            .id(server.sourceID)
        } else {
            ContentUnavailableView("Server removed", systemImage: "server.rack")
                .themedBackground()
        }
    }
}
