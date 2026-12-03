import CoreGraphics
import Foundation
import MangaCore
import MangaData
import Testing
import UIKit
@testable import Tachiyomi

struct PageEnhanceTests {
    @Test func onlyImagesNarrowerThanTheScreenAreEnhanced() {
        #expect(PageEnhance.needsEnhance(imagePixelWidth: 720, displayPixelWidth: 1179))
        #expect(PageEnhance.needsEnhance(imagePixelWidth: 1170, displayPixelWidth: 1179))
        // As wide or wider, or within rounding of it: left alone.
        #expect(!PageEnhance.needsEnhance(imagePixelWidth: 1179, displayPixelWidth: 1179))
        #expect(!PageEnhance.needsEnhance(imagePixelWidth: 1178, displayPixelWidth: 1179))
        #expect(!PageEnhance.needsEnhance(imagePixelWidth: 1600, displayPixelWidth: 1179))
        // Nothing measured yet, or no image.
        #expect(!PageEnhance.needsEnhance(imagePixelWidth: 720, displayPixelWidth: 0))
        #expect(!PageEnhance.needsEnhance(imagePixelWidth: 0, displayPixelWidth: 1179))
        #expect(!PageEnhance.needsEnhance(imagePixelWidth: 720, displayPixelWidth: .infinity))
        #expect(PageEnhance.parameters(imagePixelWidth: 1290, displayPixelWidth: 1179) == nil)
    }

    @Test func upscalesToTheDisplayWidthWithMildSharpening() throws {
        let parameters = try #require(PageEnhance.parameters(imagePixelWidth: 800, displayPixelWidth: 1200))
        #expect(parameters.scale == 1.5)
        #expect(PageEnhance.outputSize(width: 800, height: 3001, scale: parameters.scale)
            == CGSize(width: 1200, height: 4502))
        #expect(PageEnhance.sharpness.contains(parameters.sharpness))
        #expect(PageEnhance.unsharpIntensity.contains(parameters.unsharpIntensity))
        #expect(PageEnhance.unsharpRadius.contains(parameters.unsharpRadius))
        #expect(parameters.sharpenRadius == PageEnhance.sharpenRadius)
        // Mild: nowhere near Core Image's strong settings.
        #expect(PageEnhance.sharpness.upperBound <= 0.5)
        #expect(PageEnhance.unsharpIntensity.upperBound <= 0.5)
    }

    @Test func sharpeningGrowsWithTheUpscaleAndTheScaleIsCapped() throws {
        let slight = try #require(PageEnhance.parameters(imagePixelWidth: 1100, displayPixelWidth: 1179))
        let double = try #require(PageEnhance.parameters(imagePixelWidth: 590, displayPixelWidth: 1180))
        let tiny = try #require(PageEnhance.parameters(imagePixelWidth: 100, displayPixelWidth: 1179))
        #expect(slight.sharpness < double.sharpness)
        #expect(double.sharpness < tiny.sharpness)
        #expect(slight.unsharpIntensity < double.unsharpIntensity)
        #expect(double.scale == 2)
        #expect(tiny.scale == PageEnhance.maxScale)
        #expect(tiny.sharpness == PageEnhance.sharpness.upperBound)
        #expect(tiny.unsharpIntensity == PageEnhance.unsharpIntensity.upperBound)
        #expect(tiny.unsharpRadius == PageEnhance.unsharpRadius.upperBound)
    }

    @Test func rendersAtTheTargetSize() throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 60), format: {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return format
        }())
        let source = renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 60))
            UIColor.black.setFill()
            context.fill(CGRect(x: 10, y: 10, width: 20, height: 40))
        }
        let cgImage = try #require(source.cgImage)
        let parameters = try #require(PageEnhance.parameters(imagePixelWidth: 40, displayPixelWidth: 100))
        let output = try #require(PageEnhance.render(cgImage, parameters: parameters))
        #expect(output.width == 100)
        #expect(output.height == 150)
    }
}

struct ReadingPaceTests {
    private func sample(seconds: Double, lastPage: Int, left: Int = 0, read: Bool = true) -> ReadingPaceSample {
        ReadingPaceSample(timeRead: Millis(seconds * 1000), lastPageRead: lastPage, pagesLeft: left, read: read)
    }

    @Test func defaultUntilThereIsEnoughHistory() {
        #expect(ReadingPace(samples: []) == .fallback)
        let two = ReadingPace(samples: [sample(seconds: 100, lastPage: 9), sample(seconds: 100, lastPage: 9)])
        #expect(!two.isPersonal)
        #expect(two.secondsPerPage == ReadingPace.defaultSecondsPerPage)
        #expect(ReadingPace.fallback.seconds(pages: 10) == 60)
        // No page count and no chapter median: nothing to say.
        #expect(ReadingPace.fallback.seconds(pages: nil) == nil)
    }

    @Test func medianOfRecentChaptersIgnoresOutliers() {
        let samples = [
            sample(seconds: 200, lastPage: 49), // 4 s a page
            sample(seconds: 250, lastPage: 49), // 5
            sample(seconds: 9 * 3600, lastPage: 49), // left open overnight: dropped
            sample(seconds: 3, lastPage: 49), // skipped through: dropped
            sample(seconds: 300, lastPage: 49), // 6
            sample(seconds: 5000, lastPage: 49), // 100: kept, but the median holds
            sample(seconds: 40, lastPage: 0), // a single page: no rate
        ]
        let pace = ReadingPace(samples: samples)
        #expect(pace.isPersonal)
        #expect(pace.secondsPerPage == 5.5)
        #expect(pace.seconds(pages: 64) == 352)
        // Chapter median over plausible finished chapters (the 3 s and 9 h ones are out).
        #expect(pace.secondsPerChapter == 250)
    }

    @Test func aChapterLeftHalfwayCountsThePagesReached() {
        let samples = (0 ..< 3).map { _ in sample(seconds: 80, lastPage: 19, left: 30, read: false) }
        let pace = ReadingPace(samples: samples)
        #expect(pace.secondsPerPage == 4)
        // Unfinished chapters say nothing about a whole chapter.
        #expect(pace.secondsPerChapter == nil)
    }

    @Test func onlyTheMostRecentChaptersCount() {
        let recent = (0 ..< ReadingPace.recentChapters).map { _ in sample(seconds: 100, lastPage: 49) }
        let old = (0 ..< 50).map { _ in sample(seconds: 1000, lastPage: 49) }
        #expect(ReadingPace(samples: recent + old).secondsPerPage == 2)
    }

    @Test func labels() {
        #expect(ReadingPace.label(seconds: 20) == "<1 min")
        #expect(ReadingPace.label(seconds: 352) == "~6 min")
        #expect(ReadingPace.label(seconds: 3600) == "~1 h")
        #expect(ReadingPace.label(seconds: 4200) == "~1 h 10 min")
    }
}

struct ChapterTimeEstimateTests {
    private func chapter(_ id: Int64, read: Bool = false, lastPage: Int = 0, left: Int = 0) -> ChapterRecord {
        var record = ChapterRecord(mangaID: 1, chapter: SChapter(url: "/c/\(id)", name: "Ch. \(id)"), sourceOrder: 0)
        record.id = id
        record.read = read
        record.lastPageRead = lastPage
        record.pagesLeft = left
        return record
    }

    private let pace = ReadingPace(secondsPerPage: 6, secondsPerChapter: nil, isPersonal: true)

    @Test func pageCountsComeFromDownloadsThenProgress() {
        #expect(ChapterTimeEstimate.knownPages(chapter(1)) == nil)
        #expect(ChapterTimeEstimate.knownPages(chapter(1, read: true, lastPage: 39)) == 40)
        #expect(ChapterTimeEstimate.knownPages(chapter(1, lastPage: 9, left: 20)) == 30)
        let counts = ChapterTimeEstimate.pageCounts(
            chapters: [chapter(1, read: true, lastPage: 39), chapter(2), chapter(3)],
            downloaded: [3: 64]
        )
        #expect(counts == [1: 40, 3: 64])
        #expect(ChapterTimeEstimate.medianPages([40, 64, 50]) == 50)
        #expect(ChapterTimeEstimate.medianPages([]) == nil)
    }

    @Test func unreadChaptersGetAnEstimate() {
        let chapters = [
            chapter(1, read: true, lastPage: 39), // read: none
            chapter(2, read: true, lastPage: 59),
            chapter(3), // downloaded, 60 pages: 6 min
            chapter(4), // unknown: the series' median (50): 5 min
            chapter(5, lastPage: 9, left: 20), // started: what is left
        ]
        let labels = ChapterTimeEstimate.labels(chapters: chapters, downloaded: [3: 60], pace: pace)
        #expect(labels[1] == nil)
        #expect(labels[2] == nil)
        #expect(labels[3] == "~6 min")
        #expect(labels[4] == "~5 min")
        #expect(labels[5] == "~2 min left")
    }

    @Test func noPageCountsAnywhereMeansNoEstimate() {
        let labels = ChapterTimeEstimate.labels(chapters: [chapter(1), chapter(2)], downloaded: [:], pace: pace)
        #expect(labels.isEmpty)
    }

    @Test func theTransitionCardSaysHowLongTheNextChapterTakes() {
        #expect(ChapterHandoff.nextLine(next: "Ch 41", availability: .downloaded, pages: 64, estimate: "~6 min")
            == "Next: Ch 41 · Downloaded · 64 pages · ~6 min")
        #expect(ChapterHandoff.nextLine(next: nil, availability: .downloaded, pages: 64, estimate: "~6 min")
            == "No next chapter")
    }
}

struct SeriesAutoScrollSpeedTests {
    @Test @MainActor func seriesKeepTheirOwnSpeedAndFallBackToTheDefault() throws {
        let suite = "series-speed-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ReaderSettings(defaults: defaults)
        settings.autoScrollSpeed = 5
        #expect(settings.autoScrollSpeed(for: 7) == 5)
        #expect(!settings.hasOwnAutoScrollSpeed(7))

        settings.setAutoScrollSpeed(8, for: 7)
        #expect(settings.autoScrollSpeed(for: 7) == 8)
        #expect(settings.hasOwnAutoScrollSpeed(7))
        // Other series and the default are untouched.
        #expect(settings.autoScrollSpeed(for: 9) == 5)
        #expect(settings.autoScrollSpeed == 5)
        // The default moving doesn't move a series with its own.
        settings.autoScrollSpeed = 2
        #expect(settings.autoScrollSpeed(for: 7) == 8)
        #expect(settings.autoScrollSpeed(for: 9) == 2)

        // Kept across launches, clamped.
        settings.setAutoScrollSpeed(99, for: 3)
        let reloaded = ReaderSettings(defaults: defaults)
        #expect(reloaded.autoScrollSpeed(for: 7) == 8)
        #expect(reloaded.autoScrollSpeed(for: 3) == AutoScrollSpeed.levels.upperBound)

        reloaded.resetAutoScrollSpeed(for: 7)
        #expect(reloaded.autoScrollSpeed(for: 7) == 2)
        #expect(!reloaded.hasOwnAutoScrollSpeed(7))
        #expect(ReaderSettings(defaults: defaults).autoScrollSpeed(for: 7) == 2)

        // Without a series the default changes.
        reloaded.setAutoScrollSpeed(6, for: nil)
        #expect(reloaded.autoScrollSpeed == 6)
        #expect(reloaded.autoScrollSpeed(for: nil) == 6)
    }

    @Test @MainActor func enhanceIsOffByDefaultAndPersists() throws {
        let suite = "enhance-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ReaderSettings(defaults: defaults)
        #expect(!settings.enhancePages)
        settings.enhancePages = true
        #expect(ReaderSettings(defaults: defaults).enhancePages)
        #expect(SyncedSettings.kinds[ReaderSettings.Keys.enhancePages] == .bool)
    }
}
