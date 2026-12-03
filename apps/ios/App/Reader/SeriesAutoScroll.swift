import Foundation

/// Auto-scroll speed remembered per series: changing the speed while reading a series (the
/// reader's quick settings) saves it for that series, which then reads at it every time; series
/// never changed use the default speed from Settings. Stored on this device by manga ID, not
/// synced (IDs are local).
extension ReaderSettings {
    /// The long strip's auto-scroll level for a series: its own, or the default.
    func autoScrollSpeed(for mangaID: Int64?) -> Int {
        mangaID.flatMap { seriesAutoScrollSpeeds[$0] } ?? autoScrollSpeed
    }

    func hasOwnAutoScrollSpeed(_ mangaID: Int64?) -> Bool {
        mangaID.map { seriesAutoScrollSpeeds[$0] != nil } ?? false
    }

    /// Saves a speed for the series; without a series it changes the default.
    func setAutoScrollSpeed(_ level: Int, for mangaID: Int64?) {
        let level = AutoScrollSpeed.clampedLevel(level)
        guard let mangaID else {
            autoScrollSpeed = level
            return
        }
        if seriesAutoScrollSpeeds[mangaID] != level {
            seriesAutoScrollSpeeds[mangaID] = level
        }
    }

    /// The series goes back to the default speed.
    func resetAutoScrollSpeed(for mangaID: Int64) {
        if seriesAutoScrollSpeeds[mangaID] != nil {
            seriesAutoScrollSpeeds[mangaID] = nil
        }
    }

    nonisolated static func loadSeriesAutoScrollSpeeds(from defaults: UserDefaults) -> [Int64: Int] {
        guard let data = defaults.data(forKey: Keys.seriesAutoScrollSpeeds),
              let stored = try? JSONDecoder().decode([String: Int].self, from: data)
        else { return [:] }
        return Dictionary(uniqueKeysWithValues: stored.compactMap { key, value in
            Int64(key).map { ($0, AutoScrollSpeed.clampedLevel(value)) }
        })
    }

    nonisolated static func saveSeriesAutoScrollSpeeds(_ speeds: [Int64: Int], to defaults: UserDefaults) {
        guard !speeds.isEmpty else {
            defaults.removeObject(forKey: Keys.seriesAutoScrollSpeeds)
            return
        }
        let stored = Dictionary(uniqueKeysWithValues: speeds.map { (String($0.key), $0.value) })
        if let data = try? JSONEncoder().encode(stored) {
            defaults.set(data, forKey: Keys.seriesAutoScrollSpeeds)
        }
    }
}
