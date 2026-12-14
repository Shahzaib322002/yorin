import Testing
@testable import MangaData

struct NovelReaderTurningTests {
    @Test func presetsActAsNineCells() {
        let grid = "next,none,prev,bookmark,menu,bookmark,next,none,prev"
        #expect(NovelReaderTurning.presetCells(zones: "edges", grid: grid).count == 9)
        #expect(NovelReaderTurning.presetCells(zones: "edges", grid: grid)[0 ... 2] == ["prev", "menu", "next"])
        #expect(NovelReaderTurning.presetCells(zones: "bottom", grid: grid)[3] == "next")
        #expect(NovelReaderTurning.presetCells(zones: "off", grid: grid).allSatisfy { $0 == "menu" })
        #expect(NovelReaderTurning.presetCells(zones: "grid", grid: grid).joined(separator: ",") == grid)
        #expect(NovelReaderTurning.presetCells(zones: "grid", grid: "prev,next")[1] == "menu")
    }

    @Test func aCellCyclesThroughTheActions() {
        var cells = NovelReaderTurning.presetCells(zones: "edges", grid: "")
        var seen: [String] = []
        for _ in NovelReaderSettings.tapActions {
            let grid = NovelReaderTurning.cycle(cells, cell: 4)
            cells = grid.split(separator: ",").map(String.init)
            seen.append(cells[4])
        }
        #expect(seen.last == "menu")
        #expect(Set(seen) == Set(NovelReaderSettings.tapActions))
        #expect(NovelReaderSettings().applying(["tapGrid": .string(cells.joined(separator: ","))]).tapGrid
            .isEmpty == false)
    }

    @Test func everyStatusItemHasASample() {
        for item in NovelReaderSettings.statusItems where item != "none" {
            #expect(!NovelReaderTurning.sample(of: item).isEmpty, "\(item)")
        }
    }
}
