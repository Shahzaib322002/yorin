import CoreGraphics
import SwiftUI

/// J2K's page layout for the paged viewers (`page_layout`); raw values are its preference values.
enum PageLayout: Int, CaseIterable, Identifiable {
    case single = 0
    case double = 1
    /// Two pages side by side when the window is wider than tall, one otherwise.
    case automatic = 2

    var id: Int {
        rawValue
    }

    var title: String {
        switch self {
        case .single: "Single page"
        case .double: "Double pages"
        case .automatic: "Automatic"
        }
    }

    var systemImage: String {
        switch self {
        case .single: "rectangle.portrait"
        case .double: "book"
        case .automatic: "rectangle.portrait.on.rectangle.portrait"
        }
    }

    /// Whether pages are shown in pairs in a window of `size`.
    func showsSpreads(in size: CGSize) -> Bool {
        switch self {
        case .single: false
        case .double: true
        // Landscape, or a wide window; a narrow Split View or Slide Over window keeps one page.
        case .automatic: size.width > size.height && size.width >= 500
        }
    }
}

/// One reader item for pairing: a page, or a chapter transition (no chapter).
struct SpreadUnit: Equatable {
    let id: String
    /// Nil for a chapter transition, which always stands alone.
    var chapterID: Int64?
    /// A page wider than tall (a two-page spread already), shown alone as J2K does.
    var wide = false
}

/// What the paged viewer shows at once: one item, or two pages side by side. `ids` are in
/// reading order.
struct ReaderSpread: Equatable, Identifiable {
    let ids: [String]

    var id: String {
        ids[0]
    }

    /// The item the reader counts as being read: the later page, so finishing a chapter whose
    /// last page is paired still marks it read.
    var last: String {
        ids[ids.count - 1]
    }
}

/// J2K's double page pairing (`PagerViewerAdapter.setJoinedItems`).
enum SpreadLayout {
    /// Pairs pages in reading order, chapter by chapter. Wide pages and transitions stand alone;
    /// `shift` puts each chapter's first page alone, moving every later pair along by one.
    static func pair(_ units: [SpreadUnit], shift: Bool) -> [ReaderSpread] {
        var spreads: [ReaderSpread] = []
        var index = 0
        while index < units.count {
            let unit = units[index]
            let firstOfChapter = index == 0 || units[index - 1].chapterID != unit.chapterID
            guard let chapter = unit.chapterID, !unit.wide, !(shift && firstOfChapter),
                  index + 1 < units.count, units[index + 1].chapterID == chapter, !units[index + 1].wide
            else {
                spreads.append(ReaderSpread(ids: [unit.id]))
                index += 1
                continue
            }
            spreads.append(ReaderSpread(ids: [unit.id, units[index + 1].id]))
            index += 2
        }
        return spreads
    }

    /// Every item alone: the single page layout.
    static func single(_ units: [SpreadUnit]) -> [ReaderSpread] {
        units.map { ReaderSpread(ids: [$0.id]) }
    }

    /// A spread's items left to right on screen. Right to left reading puts the first page on
    /// the right; J2K's "invert double pages" swaps the two.
    static func screenOrder(_ spread: ReaderSpread, rightToLeft: Bool, inverted: Bool) -> [String] {
        rightToLeft != inverted ? spread.ids.reversed() : spread.ids
    }

    /// The index of the spread holding an item.
    static func index(of id: String, in spreads: [ReaderSpread]) -> Int? {
        spreads.firstIndex { $0.ids.contains(id) }
    }

    /// The item to move to `step` spreads away (in reading order) from the one holding `id`.
    static func target(from id: String, step: Int, in spreads: [ReaderSpread]) -> String? {
        guard let index = index(of: id, in: spreads), spreads.indices.contains(index + step) else { return nil }
        return spreads[index + step].last
    }
}

extension ReaderModel {
    /// The items as the paged viewer pairs them, with each loaded page's shape.
    func spreads(double: Bool, shift: Bool) -> [ReaderSpread] {
        guard double else { return items.map { ReaderSpread(ids: [$0.id]) } }
        let units = items.map { item -> SpreadUnit in
            switch item {
            // Read only when pairing, so single pages do not redraw the reader as images load.
            case let .page(page): SpreadUnit(id: page.id, chapterID: page.chapterID, wide: (page.aspectRatio ?? 0) > 1)
            case .transition: SpreadUnit(id: item.id)
            }
        }
        return SpreadLayout.pair(units, shift: shift)
    }
}

/// Two pages side by side in the paged viewer. Once both have loaded they zoom together, as J2K
/// joins them into one image; until then each shows its own progress or error.
struct SpreadPageView: View {
    /// Left to right on screen.
    let pages: [ReaderPage]
    let model: ReaderModel

    var body: some View {
        let settings = ReaderSettings.shared
        let display = settings.display(for: model.seriesFlags, mode: model.readingMode)
        let images = pages.compactMap { $0.state == .ready ? $0.displayImage(cropped: display.cropBorders) : nil }
        if images.count == pages.count {
            ZoomablePage(
                images: images,
                display: display,
                filters: settings.filters(for: model.mangaID),
                doubleTapDuration: settings.doubleTapSpeed.duration,
                panelReading: model.panelReading(for: pages, cropped: display.cropBorders)
            )
        } else {
            HStack(spacing: 0) {
                ForEach(pages) { page in
                    ReaderPageView(page: page, model: model, zoomable: false) { model.retry(page) }
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(maxHeight: .infinity)
        }
    }
}
