import MangaCore
import MangaData
import SwiftUI

/// A chapter to open in the reader.
struct TVReaderRequest: Identifiable {
    let mangaID: Int64
    let chapterID: Int64

    var id: Int64 {
        chapterID
    }
}

/// The manga title page: cover, status and synopsis, Read or Continue, the library toggle, and the chapter list with
/// read markers. Every control is focusable with the remote; long press on a chapter marks it read or unread.
struct TVMangaTitleView: View {
    @Environment(TVModel.self) private var app
    @State private var model: TVMangaTitleModel
    @State private var showSynopsis = false
    @State private var reading: TVReaderRequest?
    @FocusState private var focus: TVFocusID?
    @State private var memory = TVFocusMemory()

    init(mangaID: Int64) {
        _model = State(initialValue: TVMangaTitleModel(mangaID: mangaID))
    }

    private var referer: String? {
        model.manga.flatMap { app.manga.referer(sourceID: $0.source) }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            TVBackdrop(url: model.manga?.thumbnailURL, referer: referer)
                .ignoresSafeArea()
            TVScrims().ignoresSafeArea()
            Color.black.opacity(0.45).ignoresSafeArea()
            content
        }
        .background(TVTheme.background)
        .ignoresSafeArea()
        .environment(\.tvFocus, $focus)
        .environment(\.tvInset, TVTheme.safeSide)
        .environment(\.tvMemory, memory)
        .defaultFocus($focus, .item("manga.read"))
        .task {
            await model.load(app: app)
            #if DEBUG
                debugOpenReader()
            #endif
        }
        .sheet(isPresented: $showSynopsis) {
            TVTextSheet(title: model.manga?.title ?? "", text: model.manga?.description ?? "")
        }
        .fullScreenCover(item: $reading) { request in
            TVReaderScreen(mangaID: request.mangaID, chapterID: request.chapterID).environment(app)
        }
        .alert("Yorin", isPresented: Binding(get: { model.notice != nil }, set: {
            if !$0 {
                model.notice = nil
            }
        })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.notice ?? "")
        }
    }

    @ViewBuilder
    private var content: some View {
        if case let .failed(message) = model.phase, model.chapters.isEmpty {
            TVErrorState(what: "Couldn't open this title", detail: message) {
                Task { await model.refresh(app: app) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: TVTheme.space4) {
                    header
                    chapterList
                }
                .padding(.horizontal, TVTheme.safeSide)
                .padding(.vertical, TVTheme.safeVertical)
            }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .top, spacing: TVTheme.space5) {
            TVRemoteImage(
                url: model.manga?.thumbnailURL, width: 360, height: 540, referer: referer
            )
            .clipShape(RoundedRectangle(cornerRadius: TVTheme.cornerRadius, style: .continuous))
            .shadow(color: .black.opacity(0.5), radius: 30, y: 16)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: TVTheme.space2) {
                Text(model.manga?.title ?? " ")
                    .font(TVTheme.Fonts.title)
                    .foregroundStyle(TVTheme.text)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                if !facts.isEmpty {
                    Text(facts).font(TVTheme.Fonts.bodyMedium).foregroundStyle(TVTheme.secondary).lineLimit(1)
                }
                synopsis
                buttons.padding(.top, TVTheme.space2)
            }
            .frame(maxWidth: 1100, alignment: .leading)
        }
        .focusSection()
    }

    private var facts: String {
        guard let manga = model.manga else { return "" }
        let status = MangaStatus(rawValue: manga.status).flatMap(Self.statusName)
        let count = model.chapters.isEmpty ? nil : "\(model.chapters.count) chapters"
        return [manga.author, status, count].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: "  ·  ")
    }

    private static func statusName(_ status: MangaStatus) -> String? {
        switch status {
        case .unknown: nil
        case .ongoing: "Ongoing"
        case .completed: "Completed"
        case .licensed: "Licensed"
        case .publishingFinished: "Publishing finished"
        case .cancelled: "Cancelled"
        case .onHiatus: "On hiatus"
        }
    }

    @ViewBuilder
    private var synopsis: some View {
        if let text = model.manga?.description, !text.isEmpty {
            Button { showSynopsis = true } label: {
                Text(text)
                    .font(TVTheme.Fonts.body)
                    .foregroundStyle(TVTheme.text.opacity(0.9))
                    .lineLimit(4)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .tvFocusable("manga.synopsis")
            .accessibilityHint("Shows the full text")
        } else if model.phase.isLoading {
            RoundedRectangle(cornerRadius: 8).fill(TVTheme.surface).frame(width: 800, height: 100).tvShimmer()
        }
    }

    private var buttons: some View {
        HStack(spacing: TVTheme.space3) {
            Button { start(model.resume ?? model.chapters.last) } label: {
                Label(readTitle, systemImage: "book.fill").font(TVTheme.Fonts.button)
            }
            .buttonStyle(TVPrimaryButtonStyle())
            .disabled(model.chapters.isEmpty)
            .tvFocusable("manga.read", first: true)
            Button { Task { await model.toggleLibrary(app: app) } } label: {
                Label(
                    model.inLibrary ? "In library" : "Add to library",
                    systemImage: model.inLibrary ? "checkmark" : "plus"
                )
                .font(TVTheme.Fonts.button)
            }
            .buttonStyle(.bordered)
            .tvFocusable("manga.library")
            Button { Task { await model.refresh(app: app) } } label: {
                Label(model.refreshing ? "Refreshing…" : "Refresh", systemImage: "arrow.clockwise")
                    .font(TVTheme.Fonts.button)
            }
            .buttonStyle(.bordered)
            .disabled(model.refreshing)
            .tvFocusable("manga.refresh")
        }
        .focusSection()
    }

    private var readTitle: String {
        guard let chapter = model.resume else {
            return model.chapters.isEmpty ? (model.phase.isLoading ? "Loading chapters…" : "No chapters") : "Read again"
        }
        let label = chapter.isRecognizedNumber ? "chapter \(TVMangaText.number(chapter.chapterNumber))" : "this chapter"
        return model.hasStarted ? "Continue \(label)" : "Read \(label)"
    }

    // MARK: Chapters

    @ViewBuilder
    private var chapterList: some View {
        if model.phase.isLoading, model.chapters.isEmpty {
            VStack(spacing: TVTheme.space2) {
                ForEach(0 ..< 4, id: \.self) { _ in TVListRowSkeleton() }
            }
        } else if model.chapters.isEmpty {
            TVNote(text: "This title has no chapters yet.", systemImage: "tray")
        } else {
            VStack(alignment: .leading, spacing: TVTheme.space2) {
                HStack {
                    TVSectionTitle(text: "Chapters")
                    Spacer()
                    Text("\(model.readCount) of \(model.chapters.count) read")
                        .font(TVTheme.Fonts.caption).foregroundStyle(TVTheme.secondary)
                }
                LazyVStack(spacing: TVTheme.space2) {
                    ForEach(model.chapters) { chapter in
                        TVMangaChapterRow(chapter: chapter, open: { start(chapter) }, actions: actions(chapter))
                    }
                }
            }
            .focusSection()
        }
    }

    private func actions(_ chapter: ChapterRecord) -> [TVCardAction] {
        [
            TVCardAction(
                title: chapter.read ? "Mark as unread" : "Mark as read",
                systemImage: chapter.read ? "eye.slash" : "eye"
            ) { Task { await model.setRead(chapter, !chapter.read, app: app) } },
            TVCardAction(title: "Mark this and older as read", systemImage: "eye.fill") {
                Task { await model.markReadUpTo(chapter, app: app) }
            },
        ]
    }

    private func start(_ chapter: ChapterRecord?) {
        guard let chapter, let id = chapter.id else { return }
        reading = TVReaderRequest(mangaID: model.mangaID, chapterID: id)
    }

    #if DEBUG
        /// `-tvReader` opens the first unread chapter in the reader once the page has loaded.
        private func debugOpenReader() {
            guard TVSeed.enabled, CommandLine.arguments.contains("-tvReader") else { return }
            Task {
                try? await Task.sleep(for: .seconds(1))
                if let chapter = model.resume ?? model.chapters.last {
                    start(chapter)
                }
            }
        }
    #endif
}

/// One chapter: a read marker, the name, scanlator and date, and where you stopped. White while focused.
struct TVMangaChapterRow: View {
    let chapter: ChapterRecord
    let open: () -> Void
    let actions: [TVCardAction]

    var body: some View {
        Button(action: open) {
            HStack(spacing: TVTheme.space3) {
                Image(systemName: marker)
                    .font(.system(size: 34))
                    .frame(width: 48)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(chapter.name).font(TVTheme.Fonts.bodyMedium).lineLimit(1)
                    let detail = TVMangaText.chapterDetail(chapter)
                    if !detail.isEmpty {
                        Text(detail).font(TVTheme.Fonts.caption).opacity(0.7).lineLimit(1)
                    }
                }
                .opacity(chapter.read ? 0.55 : 1)
                Spacer(minLength: TVTheme.space3)
                if let status {
                    Text(status).font(TVTheme.Fonts.bodyMedium).opacity(0.8)
                }
            }
            .padding(.horizontal, TVTheme.space3)
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
        }
        .buttonStyle(TVListRowStyle())
        .tvFocusable("chapter/\(chapter.id ?? 0)")
        .contextMenu {
            ForEach(actions) { action in
                Button { action.run() } label: { Label(action.title, systemImage: action.systemImage) }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(chapter.read ? "Read" : (chapter.lastPageRead > 0 ? "In progress" : "Unread"))
    }

    private var marker: String {
        if chapter.read {
            return "checkmark.circle.fill"
        }
        return chapter.lastPageRead > 0 ? "circle.lefthalf.filled" : "circle"
    }

    private var status: String? {
        if chapter.read {
            return "Read"
        }
        return chapter.lastPageRead > 0 ? "Page \(chapter.lastPageRead + 1)" : nil
    }
}
