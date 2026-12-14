import MangaData
import NovelCore
import SwiftUI

/// The four highlight colours of the shared reader (0 yellow, 1 green, 2 blue, 3 pink), for the sheet's dots.
enum NovelHighlightColour {
    static func colour(_ index: Int) -> Color {
        switch index {
        case 1: Color(hex: 0x6FCF97)
        case 2: Color(hex: 0x6FB1F2)
        case 3: Color(hex: 0xF29BC2)
        default: Color(hex: 0xF2D15B)
        }
    }

    static func name(_ index: Int) -> String {
        ["yellow", "green", "blue", "pink"][min(max(index, 0), 3)]
    }
}

/// Contents, Bookmarks and Highlights of the open book (`Contents panel` in the design pass): the same rows as the
/// title page with the current chapter marked and scrolled to; a bookmark or highlight opens the book there.
struct NovelReaderSheet: View {
    let model: NovelReaderModel
    @Environment(\.dismiss) private var dismiss
    @State private var folded: Set<String> = []
    @State private var query = ""

    var body: some View {
        @Bindable var extras = model.extras
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Show", selection: Binding(get: { extras.sheet ?? .contents }, set: { extras.sheet = $0 })) {
                    ForEach(NovelReaderSheetTab.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                switch extras.sheet ?? .contents {
                case .contents: contents
                case .bookmarks: bookmarks
                case .highlights: highlights
                }
            }
            .themedBackground()
            .navigationTitle(model.novel?.title ?? "Contents")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    // MARK: Contents

    private var rows: [NovelContentsRow] {
        if model.isBook {
            NovelContentsRows.book(
                tree: model.contentsTree,
                folded: folded,
                query: query,
                wordsPerMinute: model.wordsPerMinute
            )
        } else {
            NovelContentsRows.web(chapters: model.chapters, folded: [], query: query, newestFirst: false, filter: .all)
        }
    }

    private var currentRowID: String? {
        guard let id = model.chapter?.id else { return nil }
        return model.isBook ? NovelContents.node(for: id, in: model.contentsTree)?.id : "c\(id)"
    }

    private var contents: some View {
        ScrollViewReader { proxy in
            List {
                ForEach(rows) { row in
                    Button {
                        if let id = row.chapterID {
                            model.openChapter(id: id)
                        } else if row.foldable {
                            toggle(row)
                        }
                    } label: {
                        NovelContentsRowView(row: row, isCurrent: row.id == currentRowID) { toggle(row) }
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                    .id(row.id)
                }
                if rows.isEmpty {
                    Text(query.isEmpty ? "No contents in this book" : "No chapters match.")
                        .foregroundStyle(Color.novelsMuted)
                        .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .searchable(text: $query, prompt: "Search contents")
            .onAppear {
                if let current = currentRowID {
                    DispatchQueue.main.async { proxy.scrollTo(current, anchor: .center) }
                }
            }
        }
    }

    private func toggle(_ row: NovelContentsRow) {
        if folded.contains(row.id) {
            folded.remove(row.id)
        } else {
            folded.insert(row.id)
        }
    }

    // MARK: Bookmarks

    private var bookmarkRows: [NovelAnnotationRecord] {
        order(model.extras.annotations.filter { $0.kind == .bookmark })
    }

    private func order(_ list: [NovelAnnotationRecord]) -> [NovelAnnotationRecord] {
        let position: (NovelAnnotationRecord) -> Int = { record in
            model.chapters.firstIndex { $0.url == record.chapterURL } ?? Int.max
        }
        return list.sorted { position($0) != position($1) ? position($0) < position($1) : $0.createdAt < $1.createdAt }
    }

    private var bookmarks: some View {
        List {
            ForEach(bookmarkRows) { record in
                Button { model.open(record) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(record.text.isEmpty ? model.chapterName(forURL: record.chapterURL) : record.text)
                            .font(.system(.body, design: .serif))
                            .lineLimit(3)
                        meta(record)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .swipeActions { deleteButton(record) }
                .accessibilityElement(children: .combine)
                .accessibilityAction(named: "Delete") { model.delete(record) }
            }
            // Chapters bookmarked as a whole (the chapter list's bookmark) keep working as they did.
            ForEach(model.chapters.filter(\.bookmark)) { chapter in
                Button {
                    if let id = chapter.id {
                        model.openChapter(id: id)
                    }
                } label: {
                    Label(chapter.name, systemImage: "bookmark.fill")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
            }
            if bookmarkRows.isEmpty, !model.chapters.contains(where: \.bookmark) {
                empty("No bookmarks yet.", "Tap the bookmark button in the reader to save your place.")
            }
        }
        .listStyle(.plain)
    }

    // MARK: Highlights

    private var highlights: some View {
        List {
            ForEach(order(model.extras.annotations.filter { $0.kind == .highlight })) { record in
                Button { model.open(record) } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Capsule()
                            .fill(NovelHighlightColour.colour(record.color))
                            .frame(width: 4)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(record.text)
                                .font(.system(.body, design: .serif))
                                .lineLimit(4)
                            if !record.note.isEmpty {
                                Label(record.note, systemImage: "note.text")
                                    .font(.footnote)
                                    .lineLimit(3)
                                    .foregroundStyle(.secondary)
                            }
                            meta(record)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .swipeActions { deleteButton(record) }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(NovelHighlightColour.name(record.color)) highlight, \(record.text)")
                .accessibilityAction(named: "Delete") { model.delete(record) }
            }
            if !model.extras.annotations.contains(where: { $0.kind == .highlight }) {
                empty("No highlights yet.", "Select text in the reader to highlight it or add a note.")
            }
        }
        .listStyle(.plain)
    }

    private func meta(_ record: NovelAnnotationRecord) -> some View {
        Text("\(model.chapterName(forURL: record.chapterURL)) \u{B7} " +
            Date(timeIntervalSince1970: Double(record.createdAt) / 1000)
            .formatted(date: .abbreviated, time: .omitted))
            .font(.caption)
            .foregroundStyle(Color.novelsMuted)
            .lineLimit(1)
    }

    private func deleteButton(_ record: NovelAnnotationRecord) -> some View {
        Button(role: .destructive) { model.delete(record) } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    private func empty(_ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.headline)
            Text(detail).font(.footnote).foregroundStyle(Color.novelsMuted).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .listRowBackground(Color.clear)
    }
}

/// Search in the book: results grouped by chapter, each with the match in context. A book searches every chapter, a
/// web novel the downloaded ones and the open one (it says so).
struct NovelSearchSheet: View {
    let model: NovelReaderModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var extras = model.extras
        NavigationStack {
            List {
                Section {
                    if !NovelBookSearch.isValid(extras.query) {
                        Text("Type at least \(NovelBookSearch.minQuery) characters.").foregroundStyle(Color.novelsMuted)
                    } else if extras.searching {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Searching \(extras.searchDone) of \(extras.searchTotal) chapters\u{2026}")
                                .foregroundStyle(Color.novelsMuted)
                        }
                    } else if extras.results.isEmpty {
                        Text("No matches in the searched chapters.").foregroundStyle(Color.novelsMuted)
                    }
                    if extras.searchFailed > 0, !extras.searching {
                        Text("\(extras.searchFailed) chapters couldn't be read.")
                            .font(.footnote)
                            .foregroundStyle(Color.novelsMuted)
                    }
                } footer: {
                    Text(model.searchScope)
                }
                .listRowBackground(Color.clear)
                ForEach(extras.results) { result in
                    Section(result.name) {
                        ForEach(result.hits) { hit in
                            Button {
                                model.pick(hit, in: result.chapterID)
                                dismiss()
                            } label: {
                                (Text(hit.before) + Text(hit.hit).bold().foregroundColor(Color.novelsAccentText)
                                    + Text(hit.after))
                                    .font(.system(.subheadline, design: .serif))
                                    .lineLimit(3)
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(hit.before)\(hit.hit)\(hit.after)")
                            .listRowBackground(Color.clear)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .themedBackground()
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $extras.query,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Search in the book"
            )
            .onSubmit(of: .search) { model.searchChanged() }
            .task(id: extras.query) {
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled else { return }
                model.searchChanged()
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        extras.searchOpen = false
                        extras.searchBarVisible = NovelBookSearch.isValid(extras.query)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
