import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import Tachiyomi

struct AutoScrollSpeedTests {
    @Test func levelsGetFasterFromTheSlowest() {
        #expect(AutoScrollSpeed.pointsPerSecond(level: 1) == 20)
        let speeds = AutoScrollSpeed.levels.map { AutoScrollSpeed.pointsPerSecond(level: $0) }
        #expect(zip(speeds, speeds.dropFirst()).allSatisfy { $0 < $1 })
        #expect((250 ... 350).contains(AutoScrollSpeed.pointsPerSecond(level: 10)))
    }

    @Test func levelsAndIntervalsAreClamped() {
        #expect(AutoScrollSpeed.pointsPerSecond(level: 0) == AutoScrollSpeed.pointsPerSecond(level: 1))
        #expect(AutoScrollSpeed.pointsPerSecond(level: 99) == AutoScrollSpeed.pointsPerSecond(level: 10))
        #expect(AutoScrollSpeed.clampedInterval(0) == 2)
        #expect(AutoScrollSpeed.clampedInterval(100) == 30)
    }

    @Test func zoomSlowsTheContentSoTheScreenKeepsItsSpeed() {
        let plain = AutoScrollSpeed.distance(level: 1, duration: 0.5, zoom: 1)
        #expect(plain == 10)
        #expect(AutoScrollSpeed.distance(level: 1, duration: 0.5, zoom: 2) == 5)
        // Never faster than unzoomed, and nothing for no time.
        #expect(AutoScrollSpeed.distance(level: 1, duration: 0.5, zoom: 0.5) == 10)
        #expect(AutoScrollSpeed.distance(level: 1, duration: 0, zoom: 1) == 0)
    }

    @Test func slowStepsCarryOverUntilAWholePixel() {
        // A sixth of a point a frame on a 3x screen: nothing, then a pixel once enough has built up.
        var pending: CGFloat = 0
        var moved: CGFloat = 0
        for _ in 0 ..< 12 {
            pending += 1.0 / 6
            let split = AutoScrollSpeed.step(pending: pending, displayScale: 3)
            moved += split.step
            pending = split.rest
        }
        #expect(abs(moved + pending - 2) < 0.0001)
        #expect(moved > 1.6)
        let split = AutoScrollSpeed.step(pending: 0.2, displayScale: 3)
        #expect(split.step == 0)
        #expect(split.rest == 0.2)
    }

    @Test @MainActor func speedsArePersisted() throws {
        let fixture = try ReaderExtrasFixture()
        defer { fixture.remove() }
        let settings = fixture.settings
        let defaults = fixture.defaults
        #expect(settings.autoScrollSpeed == AutoScrollSpeed.defaultLevel)
        #expect(settings.autoPageInterval == AutoScrollSpeed.defaultInterval)
        settings.autoScrollSpeed = 7
        settings.autoPageInterval = 12
        let reloaded = ReaderSettings(defaults: defaults)
        #expect(reloaded.autoScrollSpeed == 7)
        #expect(reloaded.autoPageInterval == 12)
        defaults.set(50, forKey: ReaderSettings.Keys.autoScrollSpeed)
        #expect(ReaderSettings(defaults: defaults).autoScrollSpeed == 10)
    }
}

struct ReaderOrientationTests {
    @Test func flagsAreJ2Ks() {
        // J2K's OrientationType flag values.
        #expect(ReaderOrientation.free.flag == 0x08)
        #expect(ReaderOrientation.portrait.flag == 0x10)
        #expect(ReaderOrientation.landscape.flag == 0x18)
        #expect(ReaderOrientation.lockedPortrait.flag == 0x20)
        #expect(ReaderOrientation.lockedLandscape.flag == 0x28)
        #expect(ReaderOrientation.mask == 0x38)
        #expect(ReaderOrientation(flag: 4 | 0x18) == .landscape)
        #expect(ReaderOrientation(flag: 0) == .default)
    }

    @Test func seriesRotationRoundTripsAndIsNotADisplaySetting() {
        let flags = SeriesReaderFlags(orientation: .lockedCurrent)
        #expect(!flags.isCustomized)
        let encoded = flags.applied(to: ReadingMode.webtoon.rawValue)
        #expect(SeriesReaderFlags(viewerFlags: encoded).orientation == .lockedCurrent)
        #expect(SeriesReaderFlags(viewerFlags: encoded).readingMode == .default)
    }

    @Test func masks() {
        #expect(ReaderOrientation.free.mask(current: .portrait, isPad: false) == nil)
        #expect(ReaderOrientation.default.mask(current: .portrait, isPad: false) == nil)
        #expect(ReaderOrientation.portrait.mask(current: .landscapeLeft, isPad: false) == .portrait)
        #expect(ReaderOrientation.portrait.mask(current: .portrait, isPad: true) == [.portrait, .portraitUpsideDown])
        #expect(ReaderOrientation.landscape.mask(current: .portrait, isPad: false) == .landscape)
        #expect(ReaderOrientation.lockedLandscape.mask(current: .portrait, isPad: false) == .landscapeRight)
        #expect(ReaderOrientation.lockedLandscape.mask(current: .landscapeLeft, isPad: false) == .landscapeLeft)
        #expect(ReaderOrientation.lockedCurrent.mask(current: .landscapeLeft, isPad: false) == .landscapeLeft)
        #expect(ReaderOrientation.lockedCurrent.mask(current: .portraitUpsideDown, isPad: false) == .portrait)
        #expect(ReaderOrientation.lockedCurrent.mask(current: .unknown, isPad: false) == .portrait)
    }

    @Test @MainActor func seriesRotationWinsOverTheDefault() throws {
        let fixture = try ReaderExtrasFixture()
        defer { fixture.remove() }
        let settings = fixture.settings
        let defaults = fixture.defaults
        #expect(settings.orientation == .free)
        settings.orientation = .portrait
        // Stored as J2K's preference value.
        #expect(defaults.integer(forKey: "pref_rotation_type_key") == 2)
        #expect(ReaderSettings(defaults: defaults).orientation == .portrait)
        #expect(settings.orientation(for: SeriesReaderFlags()) == .portrait)
        #expect(settings.orientation(for: SeriesReaderFlags(orientation: .landscape)) == .landscape)
    }
}

struct ReaderFilterTests {
    @Test @MainActor func seriesFiltersWinOverTheDefaults() throws {
        let fixture = try ReaderExtrasFixture()
        defer { fixture.remove() }
        let settings = fixture.settings
        let defaults = fixture.defaults
        var global = settings.globalFilters
        global.grayscale = true
        settings.setFilters(global, for: 7)
        // Without its own, a series changes the defaults (J2K's keys).
        #expect(settings.grayscale)
        #expect(defaults.bool(forKey: "pref_grayscale"))
        #expect(!settings.hasOwnFilters(7))

        settings.setOwnFilters(true, for: 7)
        #expect(settings.filters(for: 7) == global)
        var own = settings.filters(for: 7)
        own.invertedColors = true
        own.colorFilter = true
        own.colorFilterMode = .darken
        own.colorFilterValue = Int(Int32(bitPattern: 0x8000_00FF))
        settings.setFilters(own, for: 7)
        #expect(settings.filters(for: 7) == own)
        #expect(!settings.invertedColors)
        #expect(settings.filters(for: 8) == settings.globalFilters)
        #expect(settings.filters(for: nil) == settings.globalFilters)

        let reloaded = ReaderSettings(defaults: defaults)
        #expect(reloaded.filters(for: 7) == own)
        #expect(reloaded.grayscale)

        settings.setOwnFilters(false, for: 7)
        #expect(settings.filters(for: 7) == settings.globalFilters)
        #expect(defaults.data(forKey: ReaderSettings.Keys.seriesFilters) == nil)
    }

    @Test func olderSavesReadWithDefaults() throws {
        let data = Data(#"{"grayscale":true,"colorFilterMode":9}"#.utf8)
        let config = try JSONDecoder().decode(ReaderFilterConfig.self, from: data)
        #expect(config == ReaderFilterConfig(grayscale: true))
    }

    @Test func brightnessFollowsJ2K() {
        #expect(ReaderFilterConfig(brightness: 50).screenBrightness == nil)
        #expect(ReaderFilterConfig(customBrightness: true, brightness: 50).screenBrightness == 0.5)
        #expect(ReaderFilterConfig(customBrightness: true, brightness: -20).screenBrightness == 0.01)
        #expect(ReaderFilterConfig(customBrightness: true, brightness: -20).dimming > 0)
        #expect(ReaderFilterConfig(customBrightness: false, brightness: -20).dimming == 0)
        #expect(!ReaderFilterConfig(customBrightness: true, brightness: -20).changesPages)
        #expect(ReaderFilterConfig(invertedColors: true).changesPages)
    }

    @Test func blendModesAreJ2Ks() {
        #expect(ColorFilterMode.allCases.map(\.rawValue) == Array(0 ... 5))
        #expect(ColorFilterMode.darken.blendMode == .darken)
    }
}

/// Reader settings on a throwaway defaults suite.
@MainActor
private struct ReaderExtrasFixture {
    let suite = "reader-extras-\(UUID().uuidString)"
    let defaults: UserDefaults
    let settings: ReaderSettings

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        settings = ReaderSettings(defaults: defaults)
    }

    func remove() {
        defaults.removePersistentDomain(forName: suite)
    }
}
