import Foundation

/// A direction the Siri Remote (or any D-pad) asks for.
public enum ReaderMove: Sendable, Equatable {
    case left, right, up, down
}

/// How pages follow each other in the paged viewer.
public enum ReaderFlow: Sendable, Equatable {
    case rightToLeft, leftToRight, vertical
}

/// What a D-pad press does in the paged viewer, for the remote-controlled readers (Apple TV).
public enum ReaderPageTurn {
    /// +1 for the next page, -1 for the previous one, 0 when the press means nothing in this flow: right to left
    /// turns forward with Left, left to right with Right, vertical with Down.
    public static func step(_ move: ReaderMove, flow: ReaderFlow) -> Int {
        switch (flow, move) {
        case (.rightToLeft, .left), (.leftToRight, .right), (.vertical, .down): 1
        case (.rightToLeft, .right), (.leftToRight, .left), (.vertical, .up): -1
        default: 0
        }
    }
}

/// The long strip (webtoon) of a remote-controlled reader: pages stacked top to bottom at one width, each as tall as
/// its shape makes it, and a vertical offset the D-pad moves in steps. Pages whose image has not loaded yet take a
/// guessed height, and when a shape turns up for a page above the view, the offset moves with it so the picture
/// the reader is looking at does not jump.
public struct ReaderStripLayout: Equatable, Sendable {
    /// The width every page is shown at.
    public var width: Double
    /// The height of the window on the strip.
    public var viewHeight: Double
    /// Width over height per page; nil until the page's image is known.
    public private(set) var aspects: [Double?]
    /// What a page of unknown shape is guessed to be, until one is known: a tall page.
    public var guessAspect: Double

    public init(width: Double, viewHeight: Double, pageCount: Int, guessAspect: Double = 0.5) {
        self.width = width
        self.viewHeight = viewHeight
        aspects = Array(repeating: nil, count: max(0, pageCount))
        self.guessAspect = guessAspect
    }

    public var pageCount: Int {
        aspects.count
    }

    /// The height of a page: its shape at the strip's width, or the average of the known ones (else the guess).
    public func height(of index: Int) -> Double {
        guard aspects.indices.contains(index) else { return 0 }
        if let aspect = aspects[index], aspect > 0 {
            return width / aspect
        }
        let known = aspects.compactMap(\.self).filter { $0 > 0 }.map { width / $0 }
        if !known.isEmpty {
            return known.reduce(0, +) / Double(known.count)
        }
        return width / guessAspect
    }

    /// The top edge of every page, and the strip's total height as the last element's end.
    public var tops: [Double] {
        var result: [Double] = []
        var y = 0.0
        for index in aspects.indices {
            result.append(y)
            y += height(of: index)
        }
        return result
    }

    public var totalHeight: Double {
        aspects.indices.reduce(0) { $0 + height(of: $1) }
    }

    /// The offsets the window can take: from the top to the strip's end at the window's bottom.
    public func clamp(_ offset: Double) -> Double {
        min(max(0, offset), max(0, totalHeight - viewHeight))
    }

    /// Whether the window is at the strip's end.
    public func isAtEnd(_ offset: Double) -> Bool {
        offset >= max(0, totalHeight - viewHeight) - 1
    }

    /// The page in the middle of the window at `offset`.
    public func pageIndex(at offset: Double) -> Int {
        guard pageCount > 0 else { return 0 }
        let middle = offset + viewHeight / 2
        let tops = tops
        var index = 0
        for (candidate, top) in tops.enumerated() where top <= middle {
            index = candidate
        }
        return index
    }

    /// The pages that touch the window at `offset`, widened by `margin` above and below.
    public func visible(at offset: Double, margin: Double = 0) -> Range<Int> {
        guard pageCount > 0 else { return 0 ..< 0 }
        let low = offset - margin
        let high = offset + viewHeight + margin
        let tops = tops
        let indices = tops.indices.filter { tops[$0] + height(of: $0) > low && tops[$0] < high }
        guard let first = indices.first, let last = indices.last else { return 0 ..< 0 }
        return first ..< last + 1
    }

    /// The offset one press moves to: `fraction` of the window down or up, clamped.
    public func scrolled(from offset: Double, forward: Bool, fraction: Double = 0.6) -> Double {
        clamp(offset + (forward ? 1 : -1) * viewHeight * fraction)
    }

    /// Records a page's shape. Returns the offset to keep the same picture in view: moved by however much the
    /// pages above the window changed in height.
    public mutating func setAspect(_ aspect: Double, at index: Int, keeping offset: Double) -> Double {
        guard aspects.indices.contains(index), aspect > 0, aspects[index] != aspect else { return offset }
        let before = tops
        let heightsBefore = aspects.indices.map { height(of: $0) }
        aspects[index] = aspect
        // The pages wholly above the window: their growth moves what the window shows.
        var shift = 0.0
        for page in aspects.indices where before[page] + heightsBefore[page] <= offset + 0.5 {
            shift += height(of: page) - heightsBefore[page]
        }
        return clamp(offset + shift)
    }
}
