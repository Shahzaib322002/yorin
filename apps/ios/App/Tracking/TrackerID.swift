import Foundation
import MangaData
import NovelCore
import SwiftUI

/// J2K's trackers (`TrackManager`), with its IDs: they are stored in the database and backups.
enum TrackerID: Int, CaseIterable, Identifiable, Codable {
    case myAnimeList = 1
    case aniList = 2
    case kitsu = 3
    case shikimori = 4
    case bangumi = 5
    case komga = 6
    case mangaUpdates = 7
    case kavita = 8
    case suwayomi = 9
    case hikka = 10
    case mangaBaka = 11
    /// Movies & TV (the Android build's ids, also in `media_track` and backups).
    case simkl = 101
    case trakt = 7701
    /// Books (novels' `novel_track` only; Android's and desktop's id).
    case hardcover = 7702
    /// Novel websites without an api, logged in on their own page (novels' `novel_track` only; Android's ids).
    case novelUpdates = 7710
    case novelList = 7711

    var id: Int {
        rawValue
    }

    var name: String {
        switch self {
        case .myAnimeList: "MyAnimeList"
        case .aniList: "AniList"
        case .kitsu: "Kitsu"
        case .shikimori: "Shikimori"
        case .bangumi: "Bangumi"
        case .komga: "Komga"
        case .mangaUpdates: "MangaUpdates"
        case .kavita: "Kavita"
        case .suwayomi: "Suwayomi"
        case .hikka: "Hikka"
        case .mangaBaka: "MangaBaka"
        case .simkl: "Simkl"
        case .trakt: "Trakt"
        case .hardcover: "Hardcover"
        case .novelUpdates: NovelSites.name(rawValue)
        case .novelList: NovelSites.name(rawValue)
        }
    }

    /// The manga trackers: everything but the Movies & TV ones. Manga screens and logic use this, never `allCases`.
    static let mangaTrackers: [TrackerID] = allCases
        .filter { !tvTrackers.contains($0) && !bookTrackers.contains($0) && !novelSiteTrackers.contains($0)
        }

    /// The book tracker: novels only, never manga or media.
    static let bookTrackers: [TrackerID] = [.hardcover]

    /// The novel websites: novels only, never manga or media.
    static let novelSiteTrackers: [TrackerID] = [.novelUpdates, .novelList]

    /// The Movies & TV trackers, in the order chips and settings use.
    static let tvTrackers: [TrackerID] = [.trakt, .simkl]

    /// Trackers that work so far; the rest show as coming soon.
    var isAvailable: Bool {
        [.aniList, .myAnimeList, .kitsu, .mangaUpdates].contains(self)
    }

    /// Logged in with a username and password in the app, rather than in a browser sheet.
    var usesPasswordLogin: Bool {
        self == .kitsu || self == .mangaUpdates
    }

    /// The tracker's statuses in J2K's order, as (stored value, title).
    var statuses: [(value: Int, title: String)] {
        switch self {
        case .myAnimeList: MALStatus.ordered.map { ($0.rawValue, $0.title) }
        case .kitsu: KitsuStatus.ordered.map { ($0.rawValue, $0.title) }
        case .mangaUpdates: MangaUpdatesStatus.ordered.map { ($0.rawValue, $0.title) }
        default: AniListStatus.ordered.map { ($0.rawValue, $0.title) }
        }
    }

    /// J2K's `readingStatus()`, `completedStatus()`, `planningStatus()` and the paused status.
    var readingStatus: Int {
        switch self {
        case .myAnimeList: MALStatus.reading.rawValue
        case .kitsu: KitsuStatus.reading.rawValue
        case .mangaUpdates: MangaUpdatesStatus.reading.rawValue
        default: AniListStatus.reading.rawValue
        }
    }

    var completedStatus: Int {
        switch self {
        case .myAnimeList: MALStatus.completed.rawValue
        case .kitsu: KitsuStatus.completed.rawValue
        case .mangaUpdates: MangaUpdatesStatus.complete.rawValue
        default: AniListStatus.completed.rawValue
        }
    }

    var planningStatus: Int {
        switch self {
        case .myAnimeList: MALStatus.planToRead.rawValue
        case .kitsu: KitsuStatus.planToRead.rawValue
        case .mangaUpdates: MangaUpdatesStatus.wishList.rawValue
        default: AniListStatus.planToRead.rawValue
        }
    }

    var pausedStatus: Int {
        switch self {
        case .myAnimeList: MALStatus.onHold.rawValue
        case .kitsu: KitsuStatus.onHold.rawValue
        case .mangaUpdates: MangaUpdatesStatus.onHold.rawValue
        default: AniListStatus.paused.rawValue
        }
    }

    /// The tracker's logo in the asset catalog, from J2K's `getLogo()`. Hikka's is a vector
    /// with a gradient in J2K and has no bitmap here.
    var logoAsset: String? {
        switch self {
        case .myAnimeList: "TrackerMyAnimeList"
        case .aniList: "TrackerAniList"
        case .kitsu: "TrackerKitsu"
        case .shikimori: "TrackerShikimori"
        case .bangumi: "TrackerBangumi"
        case .komga: "TrackerKomga"
        case .mangaUpdates: "TrackerMangaUpdates"
        case .kavita: "TrackerKavita"
        case .suwayomi: "TrackerSuwayomi"
        case .hikka, .simkl, .trakt, .hardcover, .novelUpdates, .novelList: nil
        case .mangaBaka: "TrackerMangaBaka"
        }
    }

    /// What the logo tile shows when there is no bitmap: the service's initials.
    var logoInitials: String {
        switch self {
        case .trakt: "TR"
        case .novelUpdates, .novelList: NovelSites.initials(rawValue)
        default: String(name.prefix(1))
        }
    }

    /// The tile behind the logo, J2K's `getLogoColor()`; clear where J2K's is transparent.
    var logoColor: Color {
        switch self {
        case .myAnimeList: Color(red: 46 / 255, green: 82 / 255, blue: 162 / 255)
        case .aniList: Color(red: 18 / 255, green: 25 / 255, blue: 35 / 255)
        case .kitsu: Color(red: 51 / 255, green: 37 / 255, blue: 50 / 255)
        case .shikimori: Color(red: 40 / 255, green: 40 / 255, blue: 40 / 255)
        case .bangumi: Color(red: 240 / 255, green: 145 / 255, blue: 153 / 255)
        case .hikka: Color(red: 34 / 255, green: 108 / 255, blue: 187 / 255)
        case .mangaBaka: Color(red: 124 / 255, green: 77 / 255, blue: 255 / 255)
        case .trakt: Color(red: 237 / 255, green: 28 / 255, blue: 36 / 255)
        case .simkl: Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255)
        case .hardcover: Color(red: 43 / 255, green: 52 / 255, blue: 74 / 255)
        case .novelUpdates, .novelList: Color(hex: NovelSites.brandColor(rawValue))
        case .komga, .mangaUpdates, .kavita, .suwayomi: .clear
        }
    }
}
