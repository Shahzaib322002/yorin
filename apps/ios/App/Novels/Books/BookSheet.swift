import MangaData
import NovelCore
import NovelRuntime
import SwiftUI

/// A book of the catalogues (Open Library, Google Books, AniList): cover, blurb and ids, and Find a copy, which asks
/// Project Gutenberg, the book servers and the installed plugins for it.
struct BookSheet: View {
    let book: CatalogBook
    @Environment(\.dismiss) private var dismiss
    @State private var finding = false
    /// Find a copy starts when the sheet opens; the button then reads "Look again".
    @State private var lookedOnce = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top, spacing: 16) {
                        NovelCoverView(title: book.title, coverURL: book.coverURL, cornerRadius: 6)
                            .frame(width: 110)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(book.title)
                                .font(.system(.title3, design: .serif, weight: .semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            if !book.authors.isEmpty {
                                Text(book.authors.joined(separator: ", ")).font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            if let line = detailLine {
                                Text(line).font(.caption).foregroundStyle(.secondary)
                            }
                            if book.lightNovel {
                                Text("Light novel")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.novelsAccent.opacity(0.22), in: Capsule())
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                    Button {
                        finding = true
                    } label: {
                        Label(lookedOnce ? "Look again" : "Find a copy", systemImage: "magnifyingglass")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Color.novelsAccent, in: Capsule())
                            .foregroundStyle(Color.novelsOnAccent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("book-find-copy")
                    if let description = book.description {
                        Text(description)
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text("Details from \(sources). Yorin looks for a copy in your sources; it does not sell books.")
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
            .sheet(isPresented: $finding) { BookFindCopyView(book: book, onOpened: { dismiss() }) }
            .task {
                guard !lookedOnce else { return }
                lookedOnce = true
                // A sheet raised in the same beat as its parent is dropped by UIKit, which closed the book again.
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
                finding = true
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var detailLine: String? {
        [book.year.map(String.init), book.isbn.map { "ISBN \($0)" }].compactMap(\.self).joined(separator: " · ")
            .nilIfEmpty
    }

    private var sources: String {
        var names: [String] = []
        if book.openLibrary != nil {
            names.append("Open Library")
        }
        if book.google != nil {
            names.append("Google Books")
        }
        if book.anilist != nil {
            names.append("AniList")
        }
        return names.isEmpty ? "the book catalogues" : names.joined(separator: ", ")
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}

/// The places asked for a copy, each with what it found; Add puts the copy in the library.
struct BookFindCopyView: View {
    let book: CatalogBook
    var onOpened: () -> Void = {}

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.navigate) private var navigate
    @Environment(\.openURL) private var openURL
    @State private var model: BookFindCopyModel
    @State private var webPage: WebPage?
    @State private var checking: CopyPlace?

    init(book: CatalogBook, onOpened: @escaping () -> Void = {}) {
        self.book = book
        self.onOpened = onOpened
        _model = State(initialValue: BookFindCopyModel(book: book))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(book.title).font(.headline)
                    if !book.authors.isEmpty {
                        Text(book.authors.joined(separator: ", ")).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .themedRows()
                ForEach(model.places) { place in
                    Section {
                        placeRows(place)
                    } header: {
                        Label(place.name, systemImage: place.symbol)
                    }
                    .themedRows()
                }
                if let error = model.addError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
                if model.finished, model.copies.isEmpty {
                    Section {
                        Text("No copy found. Add a book server or install a source, then try again.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .themedRows()
                }
            }
            .listStyle(.insetGrouped)
            .themedBackground()
            .navigationTitle("Find a copy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await model.start(app: app) }
            .webViewSheet(page: $webPage) {
                // The check was passed: ask that place again.
                if let place = checking {
                    checking = nil
                    await model.retry(place, app: app)
                }
            }
        }
        .presentationDetents([.large])
    }

    @ViewBuilder
    private func placeRows(_ place: CopyPlace) -> some View {
        switch model.states[place.id] {
        case .none, .searching?:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Looking…").font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(minHeight: 44)
        case let .failed(message)?:
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(.secondary)
        case let .check(message, url)?:
            VStack(alignment: .leading, spacing: 8) {
                Label("\(place.name) needs a quick check", systemImage: "checkmark.shield")
                    .font(.subheadline.weight(.semibold))
                Text(message).font(.footnote).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button("Pass the check") {
                        checking = place
                        webPage = WebPage(url: url)
                    }
                    Button("Try again") { Task { await model.retry(place, app: app) } }
                }
                .buttonStyle(.bordered)
                .frame(minHeight: 44)
            }
        case let .blocked(message, url)?:
            VStack(alignment: .leading, spacing: 8) {
                Label("\(place.name) refused the request", systemImage: "hand.raised.fill")
                    .font(.subheadline.weight(.semibold))
                Text(message).font(.footnote).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button("Try again") { Task { await model.retry(place, app: app) } }
                    if let url {
                        Button("Open in browser") { openURL(url) }
                    }
                }
                .buttonStyle(.bordered)
                .frame(minHeight: 44)
            }
        case let .found(copies)?:
            if copies.isEmpty {
                Text("No copy here").font(.subheadline).foregroundStyle(.secondary).frame(minHeight: 44)
            }
            ForEach(copies) { copy in
                row(copy)
            }
        }
    }

    private func row(_ copy: BookCopy) -> some View {
        HStack(spacing: 12) {
            NovelCoverView(title: copy.title, coverURL: copy.cover, cornerRadius: 4)
                .frame(width: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(copy.title).font(.body).lineLimit(2)
                let detail = ([copy.authors.joined(separator: ", ")] + [copy.format ?? ""]).filter { !$0.isEmpty }
                if !detail.isEmpty {
                    Text(detail.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            action(copy)
        }
        .frame(minHeight: 56)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func action(_ copy: BookCopy) -> some View {
        if let id = copy.novelID {
            Button("Open") {
                dismiss()
                onOpened()
                navigate(.novel(id: id))
            }
            .buttonStyle(.bordered)
            .tint(Color.novelsAccentText)
        } else if model.adding == copy.id {
            ProgressView()
        } else {
            Button("Add") {
                Task {
                    if await model.add(copy, app: app) != nil {
                        Haptics.play(.success)
                    }
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.novelsAccent)
            .foregroundStyle(Color.novelsOnAccent)
            .disabled(!copy.canAdd || model.adding != nil)
        }
    }
}
