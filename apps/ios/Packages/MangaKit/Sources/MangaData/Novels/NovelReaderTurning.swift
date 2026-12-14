import Foundation

/// Page turning and the status bar as the settings sheet shows them: the tap presets as the nine cells they act as,
/// the cell cycle of the 3 x 3 editor and the sample text of each status item. Port of the desktop's `turning.ts`.
public enum NovelReaderTurning {
    /// What each tap preset does in the nine cells (row by row); `grid` is the custom mapping.
    public static func presetCells(zones: String, grid: String) -> [String] {
        let column = ["prev", "menu", "next"]
        let columns = column + column + column
        switch zones {
        case "edges", "sides": return columns
        case "bottom": return ["prev", "menu", "prev", "next", "next", "next", "next", "next", "next"]
        case "off": return Array(repeating: "menu", count: 9)
        default:
            let cells = grid.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            return cells.count == 9 ? cells : columns
        }
    }

    /// The grid after a tap on `cell`: its action becomes the next one in the list.
    public static func cycle(_ cells: [String], cell: Int) -> String {
        var out = cells
        let actions = NovelReaderSettings.tapActions
        let at = actions.firstIndex(of: out[cell]) ?? actions.count - 1
        out[cell] = actions[(at + 1) % actions.count]
        return out.joined(separator: ",")
    }

    /// The sample text a status item shows in the settings preview (empty for `none`).
    public static func sample(of item: String) -> String {
        samples[item] ?? ""
    }

    private static let samples = [
        "chapterTitle": "The Stair", "bookTitle": "Two Harbours", "pageChapter": "4 / 12", "pageBook": "142 / 356",
        "percentBook": "40%", "percentChapter": "33%", "timeLeftChapter": "7 min left",
        "timeLeftBook": "5 h 2 min left", "clock": "9:41 AM", "battery": "82%",
    ]
}
