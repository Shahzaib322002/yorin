import Testing
@testable import NovelCore

struct PdfReadingTests {
    @Test func locatorAndProgress() {
        #expect(PdfReading.page(fromLocator: #"{"chapter":3,"page":12}"#, total: 20) == 12)
        #expect(PdfReading.page(fromLocator: #"{"page":99}"#, total: 20) == 19)
        #expect(PdfReading.page(fromLocator: "nope", total: 20) == 0)
        #expect(PdfReading.page(fromLocator: nil, total: 0) == 0)
        #expect(PdfReading.progress(page: 9, total: 10) == 1)
        #expect(PdfReading.progress(page: 0, total: 0) == 0)
    }

    @Test func fitScale() {
        func scale(
            _ fit: PdfReading.Fit,
            _ page: (Double, Double),
            _ box: (Double, Double),
            zoom: Double = 1
        ) -> Double {
            PdfReading.fitScale(
                fit,
                zoom: zoom,
                page: .init(width: page.0, height: page.1),
                box: .init(width: box.0, height: box.1)
            )
        }
        #expect(scale(.width, (600, 800), (300, 300)) == 0.5)
        #expect(scale(.page, (600, 800), (300, 200)) == 0.25)
        #expect(scale(.custom, (600, 800), (1, 1), zoom: 9) == 5)
        #expect(scale(.page, (0, 0), (1, 1)) == 1)
        #expect(PdfReading.zoomStep(from: 1, direction: 1) == 1.25)
        #expect(PdfReading.zoomStep(from: 5, direction: 1) == 5)
        #expect(PdfReading.fitLabel(.custom, scale: 1.234) == "123%")
    }

    @Test func prefsRoundTrip() {
        #expect(PdfReading.BookPrefs.decode(nil) == PdfReading.BookPrefs(fit: .page, zoom: 1))
        let book = PdfReading.BookPrefs(fit: .custom, zoom: 2)
        #expect(PdfReading.BookPrefs.decode(book.json) == book)
        #expect(PdfReading.BookPrefs.decode(#"{"fit":"x","zoom":99}"#).zoom == 5)
        var view = PdfReading.ViewPrefs()
        view.layout = .scroll
        view.theme = .night
        view.crop = true
        view.brightness = 0.7
        #expect(PdfReading.ViewPrefs.decode(view.json) == view)
        #expect(PdfReading.ViewPrefs.decode("{").theme == .paper)
        #expect(PdfReading.ViewPrefs.decode(#"{"brightness":9}"#).brightness == 1.2)
    }

    @Test func spreadAuto() {
        #expect(PdfReading.usesSpread(.on, boxW: 100, boxH: 900, total: 5))
        #expect(!PdfReading.usesSpread(.on, boxW: 100, boxH: 900, total: 1))
        #expect(!PdfReading.usesSpread(.off, boxW: 2000, boxH: 900, total: 5))
        #expect(PdfReading.usesSpread(.auto, boxW: 1100, boxH: 800, total: 5))
        #expect(!PdfReading.usesSpread(.auto, boxW: 400, boxH: 800, total: 5))
    }

    private func page(width: Int, height: Int, ink: (x: ClosedRange<Int>, y: ClosedRange<Int>)?) -> [UInt8] {
        var data = [UInt8](repeating: 255, count: width * height * 4)
        guard let ink else { return data }
        for y in ink.y {
            for x in ink.x {
                let base = (y * width + x) * 4
                data[base] = 0
                data[base + 1] = 0
                data[base + 2] = 0
            }
        }
        return data
    }

    @Test func cropToInk() {
        let data = page(width: 100, height: 100, ink: (30 ... 69, 20 ... 79))
        let rect = PdfReading.cropRect(rgba: data, width: 100, height: 100)
        #expect(abs(rect.x0 - 0.285) < 0.001)
        #expect(abs(rect.x1 - 0.715) < 0.001)
        #expect(abs(rect.y0 - 0.185) < 0.001)
        #expect(abs(rect.y1 - 0.815) < 0.001)
        // Blank, nearly full and tiny marks keep the whole page.
        #expect(PdfReading.cropRect(rgba: page(width: 100, height: 100, ink: nil), width: 100, height: 100) == .full)
        let full = page(width: 100, height: 100, ink: (1 ... 98, 1 ... 98))
        #expect(PdfReading.cropRect(rgba: full, width: 100, height: 100) == .full)
        let speck = page(width: 100, height: 100, ink: (10 ... 12, 10 ... 12))
        #expect(PdfReading.cropRect(rgba: speck, width: 100, height: 100) == .full)
        #expect(PdfReading.cropRect(rgba: [], width: 100, height: 100) == .full)
    }

    @Test func croppedBoxFlipsY() {
        let rect = PdfReading.Rect(x0: 0.1, y0: 0.2, x1: 0.9, y1: 0.7)
        let box = PdfReading.croppedBox(x: 0, y: 0, width: 600, height: 800, rect: rect)
        #expect(abs(box.x - 60) < 0.001)
        #expect(abs(box.y - 240) < 0.001)
        #expect(abs(box.width - 480) < 0.001)
        #expect(abs(box.height - 400) < 0.001)
    }

    @Test func status() {
        #expect(PdfReading.statusLine(pages: [11], total: 340) == "p. 12 / 340 \u{B7} 3%")
        #expect(PdfReading.statusLine(pages: [11, 12], total: 340) == "pp. 12\u{2013}13 / 340 \u{B7} 3%")
        #expect(PdfReading.statusLine(pages: [], total: 340) == "")
        #expect(PdfReading.statusLine(pages: [339], total: 340).hasSuffix("100%"))
    }

    @Test func outlineFlattens() {
        let nodes = [
            PdfReading.RawOutline(title: "  Part  One ", page: 0, children: [
                PdfReading.RawOutline(title: "Chapter 1", page: 2),
                PdfReading.RawOutline(title: "Broken", page: 500, children: [
                    PdfReading.RawOutline(title: "Kept", page: 4),
                ]),
            ]),
            PdfReading.RawOutline(title: " ", page: 6),
            PdfReading.RawOutline(title: "No page", page: nil),
            PdfReading.RawOutline(title: "End", page: 9),
        ]
        let entries = PdfReading.outlineEntries(nodes, total: 10)
        #expect(entries.map(\.title) == ["Part One", "Chapter 1", "Kept", "End"])
        #expect(entries.map(\.depth) == [0, 1, 1, 0])
        #expect(entries.map(\.page) == [0, 2, 4, 9])
        #expect(PdfReading.currentEntry(in: entries, page: 3)?.title == "Chapter 1")
        #expect(PdfReading.currentEntry(in: entries, page: 0)?.title == "Part One")
        #expect(PdfReading.filter(entries, query: "chap").map(\.title) == ["Chapter 1"])
        #expect(PdfReading.filter(entries, query: " ").count == 4)
    }

    @Test func searchSteps() {
        #expect(PdfReading.stepHit(count: 0, current: -1, direction: 1) == -1)
        #expect(PdfReading.stepHit(count: 3, current: -1, direction: 1) == 0)
        #expect(PdfReading.stepHit(count: 3, current: -1, direction: -1) == 2)
        #expect(PdfReading.stepHit(count: 3, current: 2, direction: 1) == 0)
        #expect(PdfReading.stepHit(count: 3, current: 0, direction: -1) == 2)
        #expect(PdfReading.firstHit(pages: [1, 4, 8], from: 5) == 2)
        #expect(PdfReading.firstHit(pages: [1, 4, 8], from: 9) == 0)
        #expect(PdfReading.firstHit(pages: [], from: 0) == -1)
    }
}
