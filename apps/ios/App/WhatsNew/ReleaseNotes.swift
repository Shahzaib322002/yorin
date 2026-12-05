import SwiftUI

/// One release's highlights for the "What's new" sheet. A new entry at the top of `all` shows the sheet once, told
/// apart by its `id`. Every release bumps `MARKETING_VERSION` in `project.yml` and needs its own entry, with that
/// `version`, on top: `WhatsNewTests.theLatestNotesAreForThisVersion` fails otherwise, so an update never ships
/// without the sheet. A release can also offer `switches`, settings it introduced, to turn on or off right there.
struct ReleaseNotes: Identifiable, Equatable {
    struct Highlight: Identifiable, Equatable {
        let systemImage: String
        let color: Color
        let title: String
        let detail: String

        var id: String {
            title
        }
    }

    /// Never reused or changed once shipped: it's what "seen" is stored against.
    let id: String
    /// The `MARKETING_VERSION` this entry ships with (entries before 0.22.7 have none).
    var version: String?
    let title: String
    let date: DateComponents
    let highlights: [Highlight]
    var switches: [FeatureSwitch] = []
    /// A multi-page animated sheet instead of the list, for a big feature.
    var showcase: Showcase?

    enum Showcase: Equatable {
        case media
        /// "Shiori is now Yorin" (`BrandShowcaseView`).
        case brand
        /// Yorin account: devices in sync, signing in with the phone, friends, and where to turn it on
        /// (`AccountShowcaseView`).
        case accounts
    }

    /// Newest first.
    static var all: [ReleaseNotes] {
        [
            libraryLayouts2026,
            torrents2026,
            beta2026,
            finalIDs2026,
            accounts2026,
            browseModern2026, subDub2026, mpv2026, offline2026, moviesTV2026, discover2026, yorin2026, tracking2026,
            media2026,
            englishTitles2026,
            lateNovember2026, november2026,
        ]
    }

    static var latest: ReleaseNotes {
        all[0]
    }

    /// Media batch 6: mpv as a second player engine for MKV and styled subtitles.
    private static var mpv2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-12-mpv",
            title: "MKV and styled subtitles",
            date: DateComponents(year: 2026, month: 12),
            highlights: [
                Highlight(
                    systemImage: "film.stack.fill",
                    color: .purple,
                    title: "MKV and WebM play in Yorin",
                    detail: "Streams AVPlayer can't open now play with mpv, in the same player with the same "
                        + "gestures, skips and progress."
                ),
                Highlight(
                    systemImage: "captions.bubble.fill",
                    color: .pink,
                    title: "Subtitles as the fansubs made them",
                    detail: "ASS and SSA subtitles keep their fonts, colours and positions, and every embedded "
                        + "audio and subtitle track can be picked."
                ),
                Highlight(
                    systemImage: "gearshape.2.fill",
                    color: .gray,
                    title: "Pick the engine",
                    detail: "Settings › Watching › Player engine: Automatic, Always AVPlayer or Always mpv."
                ),
            ]
        )
    }

    /// Build 58: downloads and offline playback, failover, storage and media sync (as Android 57).
    private static var offline2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-11-offline",
            title: "Watch offline",
            date: DateComponents(year: 2026, month: 11),
            highlights: [
                Highlight(
                    systemImage: "arrow.down.circle.fill",
                    color: .blue,
                    title: "Downloads",
                    detail: "Download episodes and movies with their subtitles, then play them with no connection. "
                        + "Downloads wait for Wi-Fi by default."
                ),
                Highlight(
                    systemImage: "arrow.triangle.2.circlepath",
                    color: .orange,
                    title: "Fewer dead streams",
                    detail: "When a stream fails or stalls, Yorin quietly moves to the next one and keeps your place."
                ),
                Highlight(
                    systemImage: "internaldrive.fill",
                    color: .green,
                    title: "Storage under control",
                    detail: "Delete after watching, see what each title uses, and cap the caches in Settings."
                ),
                Highlight(
                    systemImage: "icloud.fill",
                    color: .indigo,
                    title: "Watching syncs too",
                    detail: "Anime, TV and movies now sync through your sync folder, so you can continue on another "
                        + "device where you left off."
                ),
            ]
        )
    }

    /// Build 56: Movies & TV with Stremio add-ons, Trakt and Simkl, and the redone show pages (as Android 54–56).
    private static var moviesTV2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-11-movies-tv",
            title: "Movies & TV",
            date: DateComponents(year: 2026, month: 11),
            highlights: [
                Highlight(
                    systemImage: "film.stack.fill",
                    color: .purple,
                    title: "Movies & TV",
                    detail: "A third mode next to Manga and Anime: popular, top rated and new titles, "
                        + "Trakt picks for you, seasons and episodes, all in your library."
                ),
                Highlight(
                    systemImage: "puzzlepiece.extension.fill",
                    color: .indigo,
                    title: "Stremio add-ons",
                    detail: "Add any add-on by link, then reorder or configure it. Play asks every add-on: "
                        + "pick the add-on, then the quality. OpenSubtitles comes built in."
                ),
                Highlight(
                    systemImage: "rectangle.stack.fill",
                    color: .pink,
                    title: "Show pages, redone",
                    detail: "Anime, TV and movie pages share the manga header, each with its own colour. "
                        + "Movies get More like this, and play without an episode list."
                ),
                Highlight(
                    systemImage: "checkmark.seal.fill",
                    color: .green,
                    title: "The right trackers",
                    detail: "Anime tracks with AniList, MyAnimeList and Kitsu; movies and TV with Trakt "
                        + "and Simkl, in a sheet as simple as the manga one."
                ),
            ]
        )
    }

    /// Build 53: Discover, the new show page, the schedule and a working update button.
    private static var discover2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-11-discover",
            title: "Discover and a new show page",
            date: DateComponents(year: 2026, month: 11),
            highlights: [
                Highlight(
                    systemImage: "safari.fill",
                    color: .indigo,
                    title: "Discover",
                    detail: "Browse › Discover: trending, this season, airing today, genres and more. "
                        + "Tap any title and Yorin finds it on your sources."
                ),
                Highlight(
                    systemImage: "play.rectangle.fill",
                    color: .pink,
                    title: "A new show page",
                    detail: "Episodes, Cast, Relations and Details tabs, a backdrop tinted by the show, "
                        + "episode search and display options, and category tools for your library."
                ),
                Highlight(
                    systemImage: "calendar",
                    color: .green,
                    title: "Airing schedule",
                    detail: "A week of airing times with countdowns and reminders, plus search scopes "
                        + "for Manga, Anime and everything at once."
                ),
                Highlight(
                    systemImage: "arrow.down.circle.fill",
                    color: .orange,
                    title: "Updates that install",
                    detail: "Yorin tells you when an update is out and installs it through SideStore. "
                        + "Settings › About can also add Yorin to SideStore."
                ),
            ]
        )
    }

    /// Build 52: the rename. The highlights are the list version of the showcase's pages.
    private static var yorin2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-11-yorin",
            title: "Shiori is now Yorin",
            date: DateComponents(year: 2026, month: 11),
            highlights: [
                Highlight(
                    systemImage: "moon.stars.fill",
                    color: .indigo,
                    title: "A new name and icon",
                    detail: "\(Brand.pronunciation), night and ring. \(Brand.tagline)"
                ),
                Highlight(
                    systemImage: "checkmark.seal.fill",
                    color: .green,
                    title: "Same app, nothing to do",
                    detail: "Your library, history, settings, downloads, backups, trackers and sign-ins stay "
                        + "where they were, and updates keep arriving in the app."
                ),
            ],
            showcase: .brand
        )
    }

    private static var tracking2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-11-anime-tracking",
            title: "Anime tracking and a better player",
            date: DateComponents(year: 2026, month: 11),
            highlights: [
                Highlight(
                    systemImage: "heart.text.square.fill",
                    color: .green,
                    title: "Anime tracking",
                    detail: "AniList, MyAnimeList and Kitsu update when you finish an episode, with Undo. "
                        + "Status shows on posters and show pages, and Track your library imports your anime lists."
                ),
                Highlight(
                    systemImage: "captions.bubble.fill",
                    color: .pink,
                    title: "Subtitles your way",
                    detail: "Styles with a live preview, two-tap sync, OpenSubtitles, "
                        + "and your choice remembered per show. Settings › Watching holds the player defaults."
                ),
                Highlight(
                    systemImage: "calendar.badge.clock",
                    color: .indigo,
                    title: "New episodes and search",
                    detail: "New episodes show in Recents › Updates with countdowns to the next ones, "
                        + "and search works on every source and across all of them."
                ),
            ]
        )
    }

    private static var media2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-11-media",
            title: "Anime, Movies & TV",
            date: DateComponents(year: 2026, month: 11),
            highlights: [
                Highlight(
                    systemImage: "rectangle.stack.badge.play.fill",
                    color: .pink,
                    title: "Three modes, one app",
                    detail: "Manga, Anime and Movies & TV each get their own library, recents, browse and search. "
                        + "Switch from the chip at the top."
                ),
                Highlight(
                    systemImage: "play.rectangle.fill",
                    color: .purple,
                    title: "A player built for anime",
                    detail: "Double-tap to seek, swipe for brightness and volume, hold for 2×, pinch to fill, "
                        + "and subtitles from the source."
                ),
                Highlight(
                    systemImage: "forward.end.fill",
                    color: .orange,
                    title: "Skip intro, resume anywhere",
                    detail: "Skip openings in one tap, pick up where you stopped and keep going with the next episode."
                ),
                Highlight(
                    systemImage: "server.rack",
                    color: .teal,
                    title: "Sources you choose",
                    detail: "Install anime sources from repos, switch servers and sub or dub, and let failover "
                        + "find a stream that plays."
                ),
                Highlight(
                    systemImage: "sparkles",
                    color: .indigo,
                    title: "Coming next",
                    detail: "Tracking on AniList, MAL and Kitsu, Discover with what's airing, and Stremio add-ons "
                        + "for shows and movies."
                ),
            ],
            switches: [.media],
            showcase: .media
        )
    }

    private static var englishTitles2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-11-english-titles",
            title: "Titles you can read",
            date: DateComponents(year: 2026, month: 11),
            highlights: [
                Highlight(
                    systemImage: "character.bubble.fill",
                    color: .indigo,
                    title: "English titles in More like this",
                    detail: "Show recommendations by their English title instead of the romaji one, "
                        + "when AniList has one. Off unless you turn it on."
                ),
                Highlight(
                    systemImage: "square.stack.3d.up.fill",
                    color: .purple,
                    title: "More like this moved up",
                    detail: "It now sits under the series description. Tap its header to fold it away; "
                        + "it stays folded on every series until you open it again."
                ),
            ],
            switches: [.englishTitles]
        )
    }

    private static var lateNovember2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-11-series-and-habits",
            title: "Your reading, your way",
            date: DateComponents(year: 2026, month: 11),
            highlights: [
                Highlight(
                    systemImage: "rectangle.stack.fill",
                    color: .blue,
                    title: "Calmer series pages",
                    detail: "Score and notes are off unless you want them, and More like this now "
                        + "sits under the chapters."
                ),
                Highlight(
                    systemImage: "target",
                    color: .green,
                    title: "Chapters today",
                    detail: "A daily count, an optional goal and a note in the reader."
                ),
                Highlight(
                    systemImage: "calendar",
                    color: .orange,
                    title: "Recaps and calendar",
                    detail: "Weekly and monthly recaps, a reading calendar and your year in review."
                ),
                Highlight(
                    systemImage: "book.pages.fill",
                    color: .indigo,
                    title: "Reader extras",
                    detail: "Enhance filter, time left in the chapter, auto-scroll speed per series, "
                        + "page bookmarks and a sleep timer."
                ),
                Highlight(
                    systemImage: "square.grid.2x2.fill",
                    color: .purple,
                    title: "Smarter library",
                    detail: "Smart shelves, Surprise me, fuzzy search and a preview of what gets updated."
                ),
            ],
            switches: [.seriesScoreAndNotes, .moreLikeThis, .dailyGoal, .readerNote]
        )
    }

    private static var november2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-11-reading-and-sync",
            title: "Smoother reading, two-way tracking",
            date: DateComponents(year: 2026, month: 11),
            highlights: [
                Highlight(
                    systemImage: "scroll.fill",
                    color: .blue,
                    title: "A steadier long strip",
                    detail: "The webtoon reader was rebuilt, so fast flings no longer jump around."
                ),
                Highlight(
                    systemImage: "slider.horizontal.below.rectangle",
                    color: .indigo,
                    title: "Reader controls",
                    detail: "Lock the rotation, let pages scroll on their own, and tint or dim them "
                        + "with colour filters."
                ),
                Highlight(
                    systemImage: "arrow.triangle.2.circlepath",
                    color: .purple,
                    title: "Two-way tracking",
                    detail: "Changes made on AniList, MyAnimeList, Kitsu and MangaUpdates now come "
                        + "back to \(Brand.name), and it offers to catch up when a tracker is ahead."
                ),
                Highlight(
                    systemImage: "chart.xyaxis.line",
                    color: .orange,
                    title: "Reading insights",
                    detail: "See your favourite genres, busiest hours, longest binge and weekly "
                        + "pace on the Statistics page."
                ),
                Highlight(
                    systemImage: "icloud.and.arrow.up.fill",
                    color: .teal,
                    title: "More in sync",
                    detail: "Settings, custom covers and reading history follow you between "
                        + "devices, and automatic backups keep a copy safe."
                ),
                Highlight(
                    systemImage: "arrow.down.circle.fill",
                    color: .green,
                    title: "Smarter downloads",
                    detail: "Download the next chapters while you read, and pick which categories "
                        + "get new chapters automatically."
                ),
                Highlight(
                    systemImage: "doc.on.doc.fill",
                    color: .pink,
                    title: "Tidier library",
                    detail: "A warning before adding a series you already have, and CBZ files can "
                        + "be imported straight into your local library."
                ),
                Highlight(
                    systemImage: "magnifyingglass",
                    color: .red,
                    title: "Grouped global search",
                    detail: "Search results are grouped by source, so it's easier to see where "
                        + "a series is available."
                ),
            ]
        )
    }
}

extension ReleaseNotes {
    /// 0.22.11: library category layouts, Show in library, clearer messages for repository links.
    private static var libraryLayouts2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-12-library-layouts",
            version: "0.22.11",
            title: "Library your way",
            date: DateComponents(year: 2026, month: 12),
            highlights: [
                Highlight(
                    systemImage: "rectangle.split.3x1.fill",
                    color: .blue,
                    title: "Category layouts",
                    detail: "Pick how your library shows its categories under Category layout: Sections, one under "
                        + "the other; Tabs, with a swipe between categories; or Title only, a quick list of names."
                ),
                Highlight(
                    systemImage: "eye.slash.fill",
                    color: .purple,
                    title: "Show in library",
                    detail: "Every category, Default included, has a Show in library switch in Settings › Library › "
                        + "Categories. Turn one off to keep it out of the library without deleting it."
                ),
                Highlight(
                    systemImage: "link.badge.plus",
                    color: .orange,
                    title: "Clearer repository links",
                    detail: "Add repository now says what you can add there, and a link Yorin can't use gets a plain "
                        + "message saying why and where it works instead, like Mihon repositories through a "
                        + "Suwayomi server. Plugin errors are no longer silent."
                ),
                Highlight(
                    systemImage: "square.and.arrow.down.on.square",
                    color: .green,
                    title: "Import from trackers",
                    detail: "Settings › Library › Import from trackers brings your AniList, MyAnimeList, Trakt and "
                        + "Simkl lists into the library, sorted into Reading, Plan to read, Watching and the rest. "
                        + "Pick the lists in a preview; titles nobody has get a Search manually shortcut."
                ),
            ]
        )
    }
}

/// Newer entries live here to keep the main body within swiftlint's length limit.
extension ReleaseNotes {
    /// 0.22.10: torrent streaming (on by default, VPN rule opt-in), fixes.
    private static var torrents2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-12-torrents",
            version: "0.22.10",
            title: "Torrent streaming",
            date: DateComponents(year: 2026, month: 12),
            highlights: [
                Highlight(
                    systemImage: "arrow.down.circle.dotted",
                    color: .purple,
                    title: "Play torrent streams",
                    detail: "Torrent and magnet streams from your add-ons now play right in Yorin. They show after the "
                        + "normal streams, play while they download and are deleted when you stop. Nothing is ever "
                        + "uploaded. The next episode starts on the same add-on and kind of stream, a torrent gets "
                        + "time to find peers, and one without peers is tried again, then the add-on's next torrent."
                ),
                Highlight(
                    systemImage: "lock.shield.fill",
                    color: .green,
                    title: "VPN rule, if you want it",
                    detail: "The first torrent explains what P2P means before it starts. Turn on Only with a VPN in "
                        + "Settings › Watching › Torrent streaming to play torrents only with a VPN."
                ),
                Highlight(
                    systemImage: "bolt.horizontal.circle.fill",
                    color: .teal,
                    title: "TorBox",
                    detail: "Paste your TorBox API key in Settings › Watching › TorBox, and torrents TorBox has cached "
                        + "play from its servers as fast \"TB ⚡\" streams, no peer to peer."
                ),
                Highlight(
                    systemImage: "bolt.horizontal.circle.fill",
                    color: .teal,
                    title: "Real-Debrid",
                    detail: "Paste your Real-Debrid API key in Settings › Watching › Real-Debrid, and torrents "
                        + "Real-Debrid has cached play from its servers as fast \"RD ⚡\" streams, no peer to peer."
                ),
                Highlight(
                    systemImage: "bell.badge.fill",
                    color: .red,
                    title: "New-episode notifications",
                    detail: "Turn them on in Settings › Watching › New episodes. Automatic library updates still "
                        + "run on the schedule in Settings › Library; the toggle only stops the alerts."
                ),
                Highlight(
                    systemImage: "rectangle.on.rectangle",
                    color: .orange,
                    title: "Home Screen widgets",
                    detail: "Add Yorin's Continue Watching and Downloads widgets to your Home Screen. A "
                        + "download's progress also shows on the lock screen and Dynamic Island while it runs."
                ),
                Highlight(
                    systemImage: "folder.fill",
                    color: .teal,
                    title: "Local video files",
                    detail: "Put videos in Documents/local/videos — the Files app shows the folder — or import "
                        + "them from Sources › Your servers & folders › Local files, and play them in the normal "
                        + "player."
                ),
                Highlight(
                    systemImage: "server.rack",
                    color: .indigo,
                    title: "Your own servers and folders",
                    detail: "Add your Jellyfin or Emby server, or a WebDAV or SMB shared folder, in Sources › Your "
                        + "servers & folders and watch your own movies and shows. Jellyfin and Emby keep your "
                        + "progress in sync. They also sit at the top of the Movies & TV and Anime libraries and with "
                        + "the sources in Browse: tap one to browse it. A server's chip in the library shows that "
                        + "server's own movies or shows, with what you saved marked. Add a Suwayomi server (Connect "
                        + "a Suwayomi server in Manga › Browse › Sources) and its sources are listed under the "
                        + "server's name with your other sources and searched with them, with your library, updates "
                        + "and the reader (setup guide at yorin.app/guides/suwayomi)."
                ),
                Highlight(
                    systemImage: "puzzlepiece.extension.fill",
                    color: .orange,
                    title: "Plugins",
                    detail: "Add Nuvio or SkyStream plugin repositories in Sources › Plugins for more streams for "
                        + "movies, shows and anime. A bundle link or a GitHub repository page works too. Plugins are "
                        + "code you choose to install; they run sandboxed."
                ),
                Highlight(
                    systemImage: "square.grid.2x2.fill",
                    color: .blue,
                    title: "Clearer Sources and categories",
                    detail: "Sources, Stremio add-ons, plugins, your servers and streaming setup are now big cards "
                        + "that say what each is for and how it's doing, each with its own Add button. Settings › "
                        + "Library › Categories now holds your categories and smart categories in one place: add, "
                        + "rename, reorder, switch smart ones on or off, and hide Default while smart categories "
                        + "already show everything in it."
                ),
                Highlight(
                    systemImage: "bolt.fill",
                    color: .pink,
                    title: "Streams as they arrive",
                    detail: "Where to watch opens at once and shows each add-on's and plugin's streams the moment it "
                        + "answers, with Retry for one that times out. Play now continues with the source you last "
                        + "watched a title on (Continue watching too), and opens Where to watch when there is none or "
                        + "when that source doesn't have the episode or can't play it. Settings › Watching › When I "
                        + "press Play also has Always ask (Continue with … and Play best match on top) and Play the "
                        + "best stream; plugins' streams come after your add-ons'. "
                        + "Anime now gets your add-ons and plugins too, and anime that Stremio lists as a TV show or "
                        + "movie says Anime, goes into the Anime library and offers your anime sources too (Move to "
                        + "Anime for ones already saved; adding one to your library puts it straight under Anime). Download asks where to download from the same way, lists "
                        + "only streams it can save and remembers your choice per title. The download button on a "
                        + "show's Episodes downloads the next 5 or 10, every unwatched or all episodes, or the ones "
                        + "you select."
                ),
                Highlight(
                    systemImage: "captions.bubble.fill",
                    color: .pink,
                    title: "Search and subtitles",
                    detail: "Search › All splits results into your library, movies, TV shows, anime and manga, with "
                        + "recent searches, and every row has Show all. Before you type it shows popular movies, TV "
                        + "shows and anime. Searching from Movies & TV or Anime finds only movies and shows or only "
                        + "anime, your library too. A show's seasons are now cards with each season's poster and "
                        + "episode count, Specials last; the small button next to Seasons switches to plain tabs. "
                        + "In the player, load your own subtitle file or search SubtitleCat, and "
                        + "pick your subtitle languages in Settings › Watching to list only those (Show all "
                        + "languages reveals the rest); Continue watching cards have an ✕. The player's episode list "
                        + "is grouped by season and opens on the one you're watching, and Up next is the next "
                        + "episode of the same season. Full screen turns to "
                        + "landscape even with the rotation lock on, and the buttons under the video all fit on "
                        + "screen."
                ),
            ]
        )
    }

    /// 0.22.9: Find repositories, the Yorin account's closed beta (waitlist and invite codes).
    private static var beta2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-12-beta",
            version: "0.22.9",
            title: "Find sources, join the beta",
            date: DateComponents(year: 2026, month: 12),
            highlights: [
                Highlight(
                    systemImage: "magnifyingglass.circle.fill",
                    color: .blue,
                    title: "Find repositories",
                    detail: "No sources yet? Tap Find repositories under Add a repository: it opens a community list "
                        + "of repository URLs. Copy one, paste it in, done."
                ),
                Highlight(
                    systemImage: "ticket.fill",
                    color: .orange,
                    title: "Yorin account: closed beta",
                    detail: "New accounts join a short waitlist before sync turns on. Got an invite code? Enter it in "
                        + "Settings › Yorin account. Existing accounts keep syncing as before."
                ),
                Highlight(
                    systemImage: "bolt.horizontal.fill",
                    color: .green,
                    title: "Lighter sync",
                    detail: "Your synced library and progress take far less space on the server, so sync stays fast "
                        + "as more people join."
                ),
            ]
        )
    }

    /// 0.22.8: the final app IDs (installs as a new app next to the old one), no built-in sources, community links.
    private static var finalIDs2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-12-final-ids",
            version: "0.22.8",
            title: "Yorin has its final name",
            date: DateComponents(year: 2026, month: 12),
            highlights: [
                Highlight(
                    systemImage: "checkmark.seal.fill",
                    color: .indigo,
                    title: "A new app, once",
                    detail: "Yorin now has its final app ID, so this version installs next to the old app instead "
                        + "of replacing it. From here on, updates install in place again."
                ),
                Highlight(
                    systemImage: "books.vertical.fill",
                    color: .green,
                    title: "Bring your library",
                    detail: "Sign in to your Yorin account, or restore a backup from the old app in Settings › "
                        + "Backup and restore. Once everything is here, delete the old app."
                        + (Social.isEnabled ? " Friends players: the League owner moves you over." : "")
                ),
                Highlight(
                    systemImage: "puzzlepiece.extension.fill",
                    color: .orange,
                    title: "Add your sources",
                    detail: "Yorin comes with no built-in sources. Go to Browse › Sources › Add a repository and "
                        + "paste a repository's URL. Extensions you already have keep updating."
                ),
                Highlight(
                    systemImage: "bubble.left.and.bubble.right.fill",
                    color: .purple,
                    title: "Join the community",
                    detail: "Settings › About now links to our Discord and GitHub. Yorin is open source, under "
                        + "the Apache 2.0 licence."
                ),
            ]
        )
    }

    /// 0.22.7: the accounts intro, with the 0.22.5 and 0.22.6 highlights (those two shipped without an entry).
    private static var accounts2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-12-accounts",
            version: "0.22.7",
            title: "Your library, everywhere",
            date: DateComponents(year: 2026, month: 12),
            highlights: [
                Highlight(
                    systemImage: "person.crop.circle.fill",
                    color: .indigo,
                    title: "Yorin account (beta)",
                    detail: "Sign in with Google or Discord to back up your library and keep chapters and episodes "
                        + "in sync on your phone, iPad, computer and TV. Optional, and off until you turn it on."
                ),
                Highlight(
                    systemImage: "qrcode.viewfinder",
                    color: .green,
                    title: "Sign in with your phone",
                    detail: "Scan the QR code another device shows and approve it here, or sign this device in "
                        + "by approving it from one that already is."
                ),
                Highlight(
                    systemImage: "person.2.fill",
                    color: .pink,
                    title: "Friends",
                    detail: "Add friends by code and recommend titles from any page. What they send shows at the "
                        + "top of your library, and Settings counts new ones."
                ),
                Highlight(
                    systemImage: "tv",
                    color: .blue,
                    title: "Send to TV",
                    detail: "Settings › Send to TV: scan the code on Yorin for Android TV and send your library, "
                        + "logins, add-ons and sources in one go."
                ),
                Highlight(
                    systemImage: "magnifyingglass",
                    color: .orange,
                    title: "AniList in anime search",
                    detail: "AniList's results come first, with pages that find streams on every matching source "
                        + "and add-on. Match with AniList links the rest."
                ),
                Highlight(
                    systemImage: "arrow.triangle.swap",
                    color: .purple,
                    title: "Watching from",
                    detail: "Move a show to another source or the add-ons from above Play or the player's Sources "
                        + "panel, and keep your progress."
                ),
            ],
            showcase: .accounts
        )
    }

    /// Build 63: the Modern Browse layout.
    private static var browseModern2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-12-browse-modern",
            title: "A new way to Browse",
            date: DateComponents(year: 2026, month: 12),
            highlights: [
                Highlight(
                    systemImage: "rectangle.stack.fill",
                    color: .blue,
                    title: "Modern Browse",
                    detail: "A featured carousel, Jump back in, shelves from your sources and the airing schedule. "
                        + "Turn it on from the … menu in Browse; Traditional stays as it was."
                ),
                Highlight(
                    systemImage: "slider.horizontal.3",
                    color: .orange,
                    title: "Make it yours",
                    detail: "Customize Browse: reorder or hide sections, choose sources, card style and cover size, "
                        + "separately for Manga, Anime and Movies & TV."
                ),
            ]
        )
    }

    /// Build 60: Sub/Dub that sticks, and Play instead of a spinner while paused.
    private static var subDub2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-12-sub-dub",
            title: "Sub or Dub, your way",
            date: DateComponents(year: 2026, month: 12),
            highlights: [
                Highlight(
                    systemImage: "waveform.badge.mic",
                    color: .pink,
                    title: "Sub | Dub next to Play",
                    detail: "Pick Sub or Dub on the anime page and every episode plays that way. If an episode "
                        + "has no dub, Yorin says so and plays the sub."
                ),
                Highlight(
                    systemImage: "captions.bubble.fill",
                    color: .purple,
                    title: "Quick switch in the player",
                    detail: "Audio & Subtitles opens with a Sub / Dub switch that keeps your place."
                ),
                Highlight(
                    systemImage: "play.circle.fill",
                    color: .green,
                    title: "Play means Play",
                    detail: "A paused video shows Play, not a loading spinner, and never starts by itself."
                ),
            ]
        )
    }
}
