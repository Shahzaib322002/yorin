import Foundation
import MangaCore
import Testing
import UIKit
@testable import Tachiyomi

struct ProgressWriteThrottleTests {
    @Test func firstPageIsWrittenAtOnceThenAtMostOncePerInterval() {
        var throttle = ProgressWriteThrottle(interval: 3)
        let start = Date(timeIntervalSince1970: 1000)
        #expect(throttle.decide(at: start, force: false) == .now)
        #expect(throttle.decide(at: start.addingTimeInterval(0.5), force: false) == .later(2.5))
        #expect(throttle.decide(at: start.addingTimeInterval(2), force: false) == .later(1))
        #expect(throttle.decide(at: start.addingTimeInterval(3), force: false) == .now)
        #expect(throttle.decide(at: start.addingTimeInterval(3.1), force: false) != .now)
    }

    @Test func theLastPageIsWrittenAtOnce() {
        var throttle = ProgressWriteThrottle(interval: 3)
        let start = Date(timeIntervalSince1970: 1000)
        _ = throttle.decide(at: start, force: false)
        #expect(throttle.decide(at: start.addingTimeInterval(0.2), force: true) == .now)
        #expect(throttle.lastWrite == start.addingTimeInterval(0.2))
    }

    @Test func aDeferredWriteStartsTheIntervalAgain() {
        var throttle = ProgressWriteThrottle(interval: 3)
        let start = Date(timeIntervalSince1970: 1000)
        _ = throttle.decide(at: start, force: false)
        throttle.wrote(at: start.addingTimeInterval(3))
        #expect(throttle.decide(at: start.addingTimeInterval(4), force: false) == .later(2))
    }

    @Test func aClockGoingBackWritesRatherThanWaitingLong() {
        var throttle = ProgressWriteThrottle(interval: 3)
        let start = Date(timeIntervalSince1970: 1000)
        _ = throttle.decide(at: start, force: false)
        #expect(throttle.decide(at: start.addingTimeInterval(-60), force: false) == .now)
    }
}

@MainActor
struct PageShapeCacheTests {
    @Test func keepsShapesByPage() {
        let cache = PageShapeCache(limit: 10)
        let shape = PageShape(
            pixelSize: CGSize(width: 800, height: 3200),
            contentRect: CGRect(x: 0, y: 10, width: 800, height: 3100)
        )
        cache.store(shape, for: "1-0")
        #expect(cache.shape(for: "1-0") == shape)
        #expect(cache.shape(for: "1-1") == nil)
    }

    @Test func dropsTheOldestPastItsLimit() {
        let cache = PageShapeCache(limit: 10)
        for index in 0 ..< 11 {
            cache.store(
                PageShape(pixelSize: CGSize(width: 800, height: 1000 + index), contentRect: nil),
                for: "1-\(index)"
            )
        }
        #expect(cache.count <= 10)
        #expect(cache.shape(for: "1-0") == nil)
        #expect(cache.shape(for: "1-10") != nil)
    }

    @Test func storingAPageAgainReplacesItsShape() {
        let cache = PageShapeCache(limit: 10)
        cache.store(PageShape(pixelSize: CGSize(width: 800, height: 1000), contentRect: nil), for: "1-0")
        cache.store(PageShape(pixelSize: CGSize(width: 800, height: 2000), contentRect: nil), for: "1-0")
        #expect(cache.count == 1)
        #expect(cache.shape(for: "1-0")?.pixelSize.height == 2000)
    }

    @Test func aPageSeenBeforeKnowsItsHeightBeforeLoading() {
        let id = "\(Int64.max - 7)-3"
        PageShapeCache.shared.store(PageShape(pixelSize: CGSize(width: 800, height: 2400), contentRect: nil), for: id)
        let page = ReaderPage(chapterID: Int64.max - 7, page: Page(index: 3))
        #expect(page.pixelSize == CGSize(width: 800, height: 2400))
        #expect(abs((page.aspectRatio ?? 0) - 1.0 / 3) < 0.0001)
        #expect(page.state == .queued)
    }
}

struct ConcurrencyGateTests {
    /// Counts work running at once.
    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var running = 0
        private(set) var peak = 0

        func enter() {
            lock.withLock {
                running += 1
                peak = max(peak, running)
            }
        }

        func leave() {
            lock.withLock { running -= 1 }
        }
    }

    @Test func runsNoMoreThanItsLimitAtOnce() async {
        let gate = ConcurrencyGate(limit: 2)
        let counter = Counter()
        let results = await withTaskGroup(of: Int.self) { group in
            for index in 0 ..< 8 {
                group.addTask {
                    await gate.run(priority: .userInitiated) {
                        counter.enter()
                        Thread.sleep(forTimeInterval: 0.02)
                        counter.leave()
                        return index
                    }
                }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
        #expect(results.sorted() == Array(0 ..< 8))
        #expect(counter.peak <= 2)
        #expect(counter.peak >= 1)
    }
}

@MainActor
struct StripPageRenderTests {
    @Test func filtersNameTheirBitmap() {
        let plain = ReaderFilterConfig()
        let gray = ReaderFilterConfig(grayscale: true)
        let tinted = ReaderFilterConfig(colorFilter: true, colorFilterValue: 0x7F00_00FF)
        #expect(StripPageRender.filtersKey(plain) != StripPageRender.filtersKey(gray))
        #expect(StripPageRender.filtersKey(tinted) != StripPageRender.filtersKey(plain))
        #expect(StripPageRender.filtersKey(gray) == StripPageRender.filtersKey(ReaderFilterConfig(grayscale: true)))
    }
}
