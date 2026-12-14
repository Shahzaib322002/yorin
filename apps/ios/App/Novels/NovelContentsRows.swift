import Foundation
import MangaData
import NovelCore
import SwiftUI

/// Words per spine chapter of an EPUB, counted once per book and kept in memory: the minutes on the title page's
/// contents, the reader's whole-book scrubber and the time left in the book.
enum NovelBookWords {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var cache: [Int64: [Int64: Int]] = [:]

    static func known(novelID: Int64) -> [Int64: Int] {
        lock.withLock { cache[novelID] ?? [:] }
    }

    /// Counts the words of every chapter file (off the main thread) and remembers them.
    static func load(novelID: Int64, book: EpubBook, chapters: [NovelChapterRecord]) async -> [Int64: Int] {
        if let cached = lock.withLock({ cache[novelID] }), cached.count >= chapters.count {
            return cached
        }
        let pairs: [(Int64, String)] = chapters.compactMap { chapter in chapter.id.map { ($0, chapter.url) } }
        let counted = await Task.detached(priority: .utility) { () -> [Int64: Int] in
            var out: [Int64: Int] = [:]
            for (id, url) in pairs {
                if let data = book.resource(at: url), let html = String(data: data, encoding: .utf8) {
                    out[id] = NovelContents.countWords(html: html)
                }
            }
            return out
        }.value
        lock.withLock { cache[novelID] = counted }
        return counted
    }
}

/// One line of a Contents list: a chapter or a heading (a volume, or a book's part), at a depth.
struct NovelContentsRow: Identifiable, Hashable {
    var id: String
    var title: String
    var depth = 0
    var chapterID: Int64?
    /// A web novel's chapter number, shown in front of the title.
    var number: String?
    /// Estimated minutes for a book's entry; the upload date for a web novel's.
    var trailing: String?
    var readState = NovelContents.ReadState.unread
    var progress = 0.0
    /// A heading that can be folded.
    var foldable = false
    var folded = false
    var summary: String?
    var downloaded = false
    var bookmark = false
    /// A PDF outline entry's 0-based page.
    var page: Int?
}

enum NovelContentsRows {
    /// A PDF's outline as rows: the title, the page on the right, the entry holding the saved page marked.
    static func outline(
        _ entries: [PdfReading.OutlineEntry],
        query: String,
        currentPage: Int?
    ) -> [NovelContentsRow] {
        let current = currentPage.flatMap { PdfReading.currentEntry(in: entries, page: $0)?.id }
        return PdfReading.filter(entries, query: query).map { entry in
            NovelContentsRow(
                id: entry.id,
                title: entry.title,
                depth: entry.depth,
                trailing: String(localized: "p. \(entry.page + 1)"),
                readState: entry.id == current ? .current : .unread,
                page: entry.page
            )
        }
    }

    /// A book's rows: the table of contents flattened, headings folded away when in `folded`, entries that match
    /// `query` (and the headings above them) only.
    static func book(
        tree: [NovelContents.Node],
        folded: Set<String>,
        query: String,
        wordsPerMinute: Double
    ) -> [NovelContentsRow] {
        let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        let nodes = NovelContents.filter(tree, query: query)
        var rows: [NovelContentsRow] = []
        func walk(_ list: [NovelContents.Node], depth: Int) {
            for node in list {
                let minutes = NovelContents.minutes(words: node.words, wordsPerMinute: wordsPerMinute)
                let isFolded = !searching && folded.contains(node.id)
                rows.append(NovelContentsRow(
                    id: node.id,
                    title: node.title,
                    depth: depth,
                    chapterID: node.chapterID,
                    trailing: minutes.map(NovelContents.minutesLabel),
                    readState: node.readState,
                    progress: node.progress,
                    foldable: !node.children.isEmpty,
                    folded: isFolded
                ))
                if !isFolded {
                    walk(node.children, depth: depth + 1)
                }
            }
        }
        walk(nodes, depth: 0)
        return rows
    }

    enum Filter: String, CaseIterable {
        case all, unread, downloaded
    }

    /// A web novel's rows: volumes as headings (when any chapter has one) over their chapters.
    static func web(
        chapters: [NovelChapterRecord],
        folded: Set<Double>,
        query: String,
        newestFirst: Bool,
        filter: Filter
    ) -> [NovelContentsRow] {
        var list = chapters
        let text = query.trimmingCharacters(in: .whitespaces)
        if !text.isEmpty {
            list = list.filter { $0.name.localizedCaseInsensitiveContains(text) }
        }
        switch filter {
        case .all: break
        case .unread: list = list.filter { !$0.read }
        case .downloaded: list = list.filter(\.downloaded)
        }
        func chapterRow(_ chapter: NovelChapterRecord, depth: Int) -> NovelContentsRow {
            NovelContentsRow(
                id: "c\(chapter.id ?? -1)",
                title: chapter.name,
                depth: depth,
                chapterID: chapter.id,
                number: chapter.number >= 0 ? numberText(chapter.number) : nil,
                trailing: chapter.dateUpload > 0
                    ? Date(timeIntervalSince1970: Double(chapter.dateUpload) / 1000)
                    .formatted(date: .abbreviated, time: .omitted) : nil,
                readState: chapter.read ? .read : (chapter.progress > 0 ? .current : .unread),
                progress: chapter.progress,
                downloaded: chapter.downloaded,
                bookmark: chapter.bookmark
            )
        }
        let groups = NovelChapterGrouping.groups(list, volume: \.volume)
        let showHeaders = groups.count > 1 || groups.first?.volume != nil
        var rows: [NovelContentsRow] = []
        for group in newestFirst ? Array(groups.reversed()) : groups {
            let key = group.volume ?? -1
            let items = newestFirst ? Array(group.items.reversed()) : group.items
            let isFolded = showHeaders && folded.contains(key) && text.isEmpty
            if showHeaders {
                let allRead = items.allSatisfy(\.read)
                rows.append(NovelContentsRow(
                    id: "v\(key)",
                    title: group.title,
                    readState: allRead ? .read : (items.contains { $0.progress > 0 || $0.read } ? .current : .unread),
                    foldable: true,
                    folded: isFolded,
                    summary: "\(items.count) \(items.count == 1 ? "chapter" : "chapters")"
                        + (allRead ? " \u{B7} read" : "")
                ))
            }
            if !isFolded {
                rows.append(contentsOf: items.map { chapterRow($0, depth: showHeaders ? 1 : 0) })
            }
        }
        return rows
    }

    static func numberText(_ number: Double) -> String {
        number == number.rounded() ? String(Int(number)) : String(number)
    }

    static func volumeKey(of row: NovelContentsRow) -> Double? {
        row.id.hasPrefix("v") ? Double(row.id.dropFirst()) : nil
    }
}

/// A row of Contents on the title page and in the reader's sheet: read state, title, minutes or date, the current
/// chapter marked with an accent bar. A heading folds and unfolds.
struct NovelContentsRowView: View {
    let row: NovelContentsRow
    var isCurrent = false
    var onFold: () -> Void = {}

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 10) {
            Capsule()
                .fill(isCurrent ? Color.novelsAccent : .clear)
                .frame(width: 3, height: 26)
                .accessibilityHidden(true)
            if row.foldable {
                Button(action: onFold) {
                    Image(systemName: row.folded ? "chevron.right" : "chevron.down")
                        .font(.caption.weight(.bold))
                        .frame(width: 28, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(row.folded ? "Expand \(row.title)" : "Collapse \(row.title)")
            } else {
                state
            }
            if let number = row.number {
                Text(number)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Color.novelsMuted)
                    .frame(minWidth: 26, alignment: .trailing)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(row.chapterID == nil && row.page == nil ? .subheadline.weight(.bold) : .body)
                    .foregroundStyle(row.readState == .read && row.chapterID != nil ? .secondary : .primary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                if let summary = row.summary {
                    Text(summary).font(.caption).foregroundStyle(Color.novelsMuted)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.leading, CGFloat(row.depth) * 16)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isCurrent ? [.isSelected] : [])
    }

    @ViewBuilder
    private var state: some View {
        switch row.readState {
        case .read:
            Image(systemName: "checkmark")
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.novelsMuted)
                .frame(width: 28)
        case .current:
            Circle().fill(Color.novelsAccent).frame(width: 9, height: 9).frame(width: 28)
        case .unread:
            Color.clear.frame(width: 28, height: 1)
        }
    }

    private var trailing: some View {
        HStack(spacing: 6) {
            if row.bookmark {
                Image(systemName: "bookmark.fill").foregroundStyle(.orange).imageScale(.small)
            }
            if row.downloaded {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(Color.novelsMuted).imageScale(.small)
            }
            if row.readState == .current, let percent = NovelReadingMath.percentLabel(row.progress) {
                Text(percent)
                    .font(.footnote.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Color.novelsAccentText)
            }
            if let text = row.trailing, !typeSize.isAccessibilitySize {
                Text(text).font(.footnote.monospacedDigit()).foregroundStyle(Color.novelsMuted)
            }
        }
    }

    private var accessibilityText: String {
        var parts = [row.number.map { "\($0), " + row.title } ?? row.title]
        switch row.readState {
        case .read: parts.append("read")
        case .current:
            if let percent = NovelReadingMath.percentLabel(row.progress) {
                parts.append("\(percent.dropLast()) percent")
            } else {
                parts.append("in progress")
            }
        case .unread: break
        }
        if isCurrent {
            parts.append("current")
        }
        if let text = row.trailing {
            parts.append(text)
        }
        if let summary = row.summary {
            parts.append(summary)
        }
        if row.bookmark {
            parts.append("bookmarked")
        }
        if row.downloaded {
            parts.append("downloaded")
        }
        return parts.joined(separator: ", ")
    }
}
