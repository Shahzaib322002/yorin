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
            lazyExtensions2026,
            fasterInstalls2026,
            engineStable2026,
            cloudStreamInstalls2026,
            sourceKinds2026,
            discordNovels2026,
            iphoneExtensions2026,
            yorinServer2026,
            removeServers2026,
            browseSources2026,
            chapterSelection2026,
            titlePages2026,
            readerChapters2026,
            sourceSheet2026,
            booksRename2026,
            novels2026,
            manageSources2026,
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
    /// 0.22.13: Novels, Continue on, Set up from your account, one Sources page, Reading habits, Minimal reader.
    private static var novels2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-12-novels",
            version: "0.22.13",
            title: "Novels",
            date: DateComponents(year: 2026, month: 12),
            highlights: [
                Highlight(
                    systemImage: "books.vertical.fill",
                    color: .orange,
                    title: "Read web novels, light novels and books",
                    detail: "Turn on Novels to get a library, sources, search and a reader with your own fonts, "
                        + "themes and progress. Import an EPUB, or open one from Files, Books or Mail."
                ),
                Highlight(
                    systemImage: "chart.bar.doc.horizontal.fill",
                    color: .blue,
                    title: "Track and sync novels",
                    detail: "Link a novel to AniList or MyAnimeList from its page, import your novel lists, and "
                        + "keep progress in backups, folder sync and your Yorin account."
                ),
                Highlight(
                    systemImage: "arrow.triangle.2.circlepath",
                    color: .green,
                    title: "New chapters in Updates",
                    detail: "Library updates refresh your web and light novels. Downloaded chapters show in "
                        + "Downloads."
                ),
                Highlight(
                    systemImage: "rectangle.stack.badge.play.fill",
                    color: .purple,
                    title: "Continue on",
                    detail: "Your signed-in devices show what you were watching or reading, so you can pick it up "
                        + "where you left off. A new switch, Show what my other devices are playing, hides the "
                        + "cards on a device."
                ),
                Highlight(
                    systemImage: "person.crop.circle.badge.checkmark",
                    color: .teal,
                    title: "Set up from your account",
                    detail: "Sign in on a new device and Yorin brings your repositories, sources, add-ons, servers "
                        + "and plugins along. Skip any row on one device with Don't set up here."
                ),
                Highlight(
                    systemImage: "square.stack.3d.up.fill",
                    color: .indigo,
                    title: "Sources on one page",
                    detail: "Manga, anime, movies and TV, novels and books in one place. Paste any link and Yorin "
                        + "works out what it is."
                ),
                Highlight(
                    systemImage: "flame.fill",
                    color: .red,
                    title: "Reading habits",
                    detail: "A daily goal from your Binge queue, streaks, a nudge at the end of a chapter and an "
                        + "optional reading lock with a PIN, under Settings › Reading habits."
                ),
                Highlight(
                    systemImage: "slider.horizontal.below.rectangle",
                    color: .pink,
                    title: "Minimal reader, your way",
                    detail: "Put the page slider on the left, right or bottom, set its height and pick up to three "
                        + "buttons. Search follows the mode you are in, and Settings › Library › Category header "
                        + "lets the bar stick or scroll away."
                ),
            ],
            switches: [.novels]
        )
    }

    private static var manageSources2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-12-manage-sources",
            version: "0.22.12",
            title: "Tidy sources, faster moves",
            date: DateComponents(year: 2026, month: 12),
            highlights: [
                Highlight(
                    systemImage: "arrow.triangle.2.circlepath",
                    color: .blue,
                    title: "Migrate many at once",
                    detail: "In Browse › Migration, open a source, tap Select or Select all and migrate them "
                        + "together. Yorin finds the best match for each, lets you change or skip any, then "
                        + "migrates them all with progress and a summary."
                ),
                Highlight(
                    systemImage: "slider.horizontal.3",
                    color: .orange,
                    title: "Manage sources",
                    detail: "One place for every repository, source, add-on and server, by Manga, Anime and "
                        + "Movies & TV, with search. Swipe or tap Edit to remove one or many; removing a repository "
                        + "can remove its sources, and servers like Suwayomi can be removed too."
                ),
            ]
        )
    }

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
    /// 0.22.19: Browse as your source list, one Sources page, Paperback restore, one switch per mode.
    private static var browseSources2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-12-browse-sources",
            version: "0.22.19",
            title: "Your sources, in one place",
            date: DateComponents(year: 2026, month: 12),
            highlights: [
                Highlight(
                    systemImage: "square.stack.3d.up",
                    color: .blue,
                    title: "Browse is your source list",
                    detail: "Each mode shows its own sources, with Get more from each repository and a floating "
                        + "Add button. Settings › Sources keeps everything in one place, with a page per repository."
                ),
                Highlight(
                    systemImage: "square.and.arrow.down",
                    color: .orange,
                    title: "Restore a Paperback backup",
                    detail: "Open a .pas4 backup in Settings › Backup to bring over your library, categories, "
                        + "chapters and progress, then move titles to your sources."
                ),
                Highlight(
                    systemImage: "switch.2",
                    color: .purple,
                    title: "One switch per mode",
                    detail: "Settings › Modes turns Manga, Anime, Movies & TV and Books on or off."
                ),
            ]
        )
    }
}

extension ReleaseNotes {
    /// 0.22.29: the engine on this iPhone stays up, big extensions install, faster start, version line, runtime 7.
    private static var engineStable2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-12-engine-stable",
            version: "0.22.29",
            title: "A steadier engine on this iPhone",
            date: DateComponents(year: 2026, month: 12),
            highlights: [
                Highlight(
                    systemImage: "bolt.shield.fill",
                    color: .blue,
                    title: "A steadier engine on this iPhone",
                    detail: "CloudStream and extensions run much more reliably: the engine no longer stops when a big "
                        + "extension runs out of memory, and it isn't wrongly shown as stopped while it works. If it "
                        + "really stops, Yorin tells you once and what to do."
                ),
                Highlight(
                    systemImage: "puzzlepiece.extension.fill",
                    color: .purple,
                    title: "Big extensions work",
                    detail: "Big extensions now install and work fully. Installs show real steps (Downloading, "
                        + "Preparing for this iPhone, Loading) and use several cores, so they are faster."
                ),
                Highlight(
                    systemImage: "hare.fill",
                    color: .green,
                    title: "Ready in seconds",
                    detail: "Installed extensions are ready in seconds after opening Yorin. New ones are prepared in "
                        + "the background without holding up the others."
                ),
                Highlight(
                    systemImage: "info.circle.fill",
                    color: .orange,
                    title: "Engine version and runtime",
                    detail: "The engine page shows its real version and runtime number, so you can see when it "
                        + "updated. The extension runtime updates to 7 and downloads automatically."
                ),
            ]
        )
    }
}

extension ReleaseNotes {
    /// 0.22.27: Install on this iPhone waits for the engine; extension runtime 6 accepts outdated repository checksums.
    private static var cloudStreamInstalls2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-12-cloudstream-installs",
            version: "0.22.27",
            title: "CloudStream installs that work",
            date: DateComponents(year: 2026, month: 12),
            highlights: [
                Highlight(
                    systemImage: "arrow.down.circle.fill",
                    color: .blue,
                    title: "Install on this iPhone just works",
                    detail: "Run extensions on this iPhone starts the engine and waits for it, so the first install "
                        + "no longer needs Try again. A stopped engine restarts once, and you see clear messages with "
                        + "a Restart button."
                ),
                Highlight(
                    systemImage: "puzzlepiece.extension.fill",
                    color: .purple,
                    title: "More CloudStream extensions install",
                    detail: "Extensions whose repository lists an outdated checksum install again. The app downloads "
                        + "the new engine once at launch and keeps your extensions."
                ),
            ]
        )
    }
}

extension ReleaseNotes {
    /// 0.22.26: source icons and kinds, CloudStream for anime, seasons, search per source, fewer crashes.
    private static var sourceKinds2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-12-source-kinds",
            version: "0.22.26",
            title: "Sources you can tell apart",
            date: DateComponents(year: 2026, month: 12),
            highlights: [
                Highlight(
                    systemImage: "square.stack.3d.up.fill",
                    color: .blue,
                    title: "Source icons and kinds",
                    detail: "Watching from, the player and Where to watch show each source's icon and a small "
                        + "badge: Aniyomi, CloudStream, Stremio or Extension. A Playing from line says which one "
                        + "you are using."
                ),
                Highlight(
                    systemImage: "play.rectangle.fill",
                    color: .purple,
                    title: "CloudStream for anime",
                    detail: "CloudStream extensions made for anime show up in Browse \u{203A} Anime, in search and "
                        + "in Watching from. Play uses the source you chose."
                ),
                Highlight(
                    systemImage: "list.number",
                    color: .orange,
                    title: "Seasons for anime sources",
                    detail: "An anime source that lists one long episode list now opens with the seasons picker."
                ),
                Highlight(
                    systemImage: "magnifyingglass",
                    color: .indigo,
                    title: "Search by source",
                    detail: "Movies & TV and Anime show each source and add-on catalog as it answers, and a "
                        + "source that hangs no longer loads forever."
                ),
                Highlight(
                    systemImage: "ladybug.fill",
                    color: .green,
                    title: "Fewer crashes",
                    detail: "Background updates and downloads no longer crash, extensions keep working after the "
                        + "engine update, and switching a source works again."
                ),
            ]
        )
    }
}

extension ReleaseNotes {
    /// 0.22.25: Discord status in the release app, novel trackers, extensions on this iPhone update themselves.
    private static var discordNovels2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-12-discord-novel-sites",
            version: "0.22.25",
            title: "Discord status and novel trackers",
            date: DateComponents(year: 2026, month: 12),
            highlights: [
                Highlight(
                    systemImage: "person.crop.circle.badge.checkmark",
                    color: .indigo,
                    title: "Discord status",
                    detail: "Show what you watch or read on your Discord profile. "
                        + "Turn it on in Settings \u{203A} Discord; it now works in the release app."
                ),
                Highlight(
                    systemImage: "books.vertical.fill",
                    color: .orange,
                    title: "Novel Updates and NovelList",
                    detail: "Track your novels on both. Sign in under Settings \u{203A} Tracking \u{203A} Novel sites."
                ),
                Highlight(
                    systemImage: "arrow.triangle.2.circlepath",
                    color: .blue,
                    title: "The extension engine updates itself",
                    detail: "The engine that runs extensions on this iPhone updates at launch, and the app tells "
                        + "you once. Your extensions and repositories are kept."
                ),
            ]
        )
    }
}

extension ReleaseNotes {
    /// 0.22.17: customizable title pages, the other title under the name, three lines of description.
    /// 0.22.18: the chapter selection bar gives feedback.
    /// 0.22.20: remove a server from Settings › Sources.
    private static var iphoneExtensions2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-12-iphone-extensions",
            version: "0.22.24",
            title: "Extensions on this iPhone",
            date: DateComponents(year: 2026, month: 12),
            highlights: [
                Highlight(
                    systemImage: "iphone",
                    color: .indigo,
                    title: "Extensions on this iPhone (beta)",
                    detail: "Mihon manga extensions now run on the iPhone itself, without a server. "
                        + "Turn on Run extensions on this iPhone in Settings \u{203A} Sources \u{203A} Manga, "
                        + "then add a Mihon repository there. Some extensions may not work yet."
                ),
                Highlight(
                    systemImage: "checkmark.shield.fill",
                    color: .green,
                    title: "Checked before it runs",
                    detail: "The app downloads the extension runtime once, about 42 MB, "
                        + "and checks it against Yorin's signature before using it."
                ),
                Highlight(
                    systemImage: "play.rectangle.on.rectangle.fill",
                    color: .orange,
                    title: "CloudStream on this iPhone (beta)",
                    detail: "Add a CloudStream repository in Browse and install its extensions right there. "
                        + "They run on this iPhone, no computer needed."
                ),
                Highlight(
                    systemImage: "book.fill",
                    color: .pink,
                    title: "A redesigned book reader",
                    detail: "The book reader now works like the manga reader, with Continuous mode, auto-scroll, "
                        + "text selection with Highlight, and a read-aloud panel with a sleep timer."
                ),
                Highlight(
                    systemImage: "arrow.down.circle.fill",
                    color: .blue,
                    title: "Downloads keep the page order",
                    detail: "With some sources, downloaded chapters had their pages mixed up. "
                        + "Download those chapters again to fix them."
                ),
            ]
        )
    }

    private static var yorinServer2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-12-yorin-server",
            version: "0.22.23",
            title: "Yorin Server and Stremio",
            date: DateComponents(year: 2026, month: 12),
            highlights: [
                Highlight(
                    systemImage: "server.rack",
                    color: .blue,
                    title: "Connect to a Yorin Server",
                    detail: "Use Mihon, Aniyomi and CloudStream extensions through a server someone runs. "
                        + "Repository links you paste are offered to it."
                ),
                Highlight(
                    systemImage: "square.and.arrow.down",
                    color: .purple,
                    title: "Import from Stremio",
                    detail: "Bring your library, progress and add-ons over with a link code. "
                        + "You see what will be added first."
                ),
                Highlight(
                    systemImage: "square.grid.2x2.fill",
                    color: .orange,
                    title: "Your library, your way",
                    detail: "Anime and Movies & TV get the Display options Manga has: grids, list, items per row "
                        + "and badges. Start in full screen in Settings \u{203A} Watching opens episodes sideways."
                ),
                Highlight(
                    systemImage: "person.2.fill",
                    color: .pink,
                    title: "Contributors",
                    detail: "Settings \u{203A} About thanks the people who wrote code for Yorin or gave it an idea, "
                        + "including Least Magician for the Discord idea."
                ),
                Highlight(
                    systemImage: "wrench.and.screwdriver.fill",
                    color: .green,
                    title: "Fixes",
                    detail: "View all on lists such as Discover opens titles the way Search does, "
                        + "and the long-press menu on a reader page is readable in every theme."
                ),
            ]
        )
    }

    private static var removeServers2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-12-remove-servers",
            version: "0.22.20",
            title: "Remove a server",
            date: DateComponents(year: 2026, month: 12),
            highlights: [
                Highlight(
                    systemImage: "server.rack",
                    color: .blue,
                    title: "Remove a server",
                    detail: "Long-press a server in Settings \u{203A} Sources, or use Remove server on its page. "
                        + "It asks first, and your library titles stay."
                ),
            ]
        )
    }

    private static var chapterSelection2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-12-chapter-selection",
            version: "0.22.18",
            title: "Clearer chapter selection",
            date: DateComponents(year: 2026, month: 12),
            highlights: [
                Highlight(
                    systemImage: "checklist",
                    color: .blue,
                    title: "Clearer chapter selection",
                    detail: "Read, Unread, Bookmark and Download on selected chapters now respond with a tap and "
                        + "close the selection, so you see the change on the list right away."
                ),
            ]
        )
    }

    private static var titlePages2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-12-title-pages",
            version: "0.22.17",
            title: "Your title pages",
            date: DateComponents(year: 2026, month: 12),
            highlights: [
                Highlight(
                    systemImage: "slider.horizontal.3",
                    color: .purple,
                    title: "Your title pages",
                    detail: "Pick the button bar's style (Connected, Tiles or Compact), its buttons and their order, "
                        + "theme-coloured or white icons, Share next to \u{22EF}, and what the \u{22EF} menu shows. "
                        + "Open \u{22EF} \u{203A} Customize page, or Settings \u{203A} Appearance \u{203A} Title pages."
                ),
                Highlight(
                    systemImage: "character.book.closed",
                    color: .blue,
                    title: "Show other title",
                    detail: "The original or English title shows under the name, when there is one."
                ),
                Highlight(
                    systemImage: "text.alignleft",
                    color: .orange,
                    title: "Three lines of description",
                    detail: "A manga's description shows three full lines before More."
                ),
            ]
        )
    }

    /// 0.22.16: chapter buttons respond at once; the Today card and its Recents option.
    private static var readerChapters2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-12-reader-chapters",
            version: "0.22.16",
            title: "Faster chapter switching",
            date: DateComponents(year: 2026, month: 12),
            highlights: [
                Highlight(
                    systemImage: "forward.end.fill",
                    color: .blue,
                    title: "Faster chapter switching",
                    detail: "Next and Previous chapter respond at once, in the regular and the minimal reader. "
                        + "A chapter loaded ahead opens instantly, and tapping twice moves two chapters."
                ),
                Highlight(
                    systemImage: "book.fill",
                    color: .orange,
                    title: "Today's reading",
                    detail: "A card at the top of Recents shows the chapters and time you read today, with your goal "
                        + "and streak. Turn it off in Recents' display options."
                ),
            ]
        )
    }

    /// 0.22.15: the source sheet's settings and status card, tidied.
    private static var sourceSheet2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-12-source-sheet",
            version: "0.22.15",
            title: "A tidier source sheet",
            date: DateComponents(year: 2026, month: 12),
            highlights: [
                Highlight(
                    systemImage: "slider.horizontal.3",
                    color: .blue,
                    title: "A tidier source sheet",
                    detail: "A source's settings show as clean rows you can change right there, All settings appears "
                        + "only when there is more to see, and the status card no longer leaves an empty line."
                ),
            ]
        )
    }

    /// 0.22.14: the Novels section is called Books.
    private static var booksRename2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-12-books-rename",
            version: "0.22.14",
            title: "Novels is now Books",
            date: DateComponents(year: 2026, month: 12),
            highlights: [
                Highlight(
                    systemImage: "books.vertical.fill",
                    color: .orange,
                    title: "Novels is now Books",
                    detail: "The section for web novels, light novels and books is called Books, with Book sources "
                        + "and Search books. Your library, settings and backups stay as they are."
                ),
            ]
        )
    }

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

extension ReleaseNotes {
    /// 0.22.31: extensions load only when used, CloudStream extensions in Where to watch for other sources' titles.
    private static var lazyExtensions2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-12-lazy-extensions",
            version: "0.22.31",
            title: "A faster start",
            date: DateComponents(year: 2026, month: 12),
            highlights: [
                Highlight(
                    systemImage: "bolt.fill",
                    color: .green,
                    title: "Faster start",
                    detail: "Extensions now load only when you use them, so the app starts faster and stays smooth "
                        + "even with many extensions installed."
                ),
                Highlight(
                    systemImage: "play.rectangle.fill",
                    color: .blue,
                    title: "Where to watch finds more",
                    detail: "CloudStream extensions now also show in Where to watch for films and series opened from "
                        + "search and other sources."
                ),
            ]
        )
    }
}

extension ReleaseNotes {
    /// 0.22.30: extensions convert with WebAssembly, CloudStream links get up to a minute, engine titles find other sources.
    private static var fasterInstalls2026: ReleaseNotes {
        ReleaseNotes(
            id: "2026-12-faster-installs",
            version: "0.22.30",
            title: "Much faster installs",
            date: DateComponents(year: 2026, month: 12),
            highlights: [
                Highlight(
                    systemImage: "bolt.fill",
                    color: .green,
                    title: "Much faster installs",
                    detail: "Extensions on this iPhone are converted with WebAssembly: big extensions install in about "
                        + "20 to 30 seconds instead of several minutes, small ones in a second or two. If it can't be "
                        + "used, for example in Lockdown Mode, Yorin falls back automatically. The extension runtime "
                        + "updates to 8 and downloads automatically."
                ),
                Highlight(
                    systemImage: "clock.fill",
                    color: .orange,
                    title: "More time to find links",
                    detail: "CloudStream sources get up to a minute to find links, so all-in-one extensions that check "
                        + "many sites no longer time out. Links found so far show after about 25 seconds, and the "
                        + "full list is ready the next time you open the picker."
                ),
                Highlight(
                    systemImage: "rectangle.stack.fill",
                    color: .blue,
                    title: "Streams from your other sources",
                    detail: "Titles from CloudStream extensions now find streams from your other sources too, such as "
                        + "Stremio add-ons and plugins. Sources that can't be asked are left out instead of showing "
                        + "Failed."
                ),
            ]
        )
    }
}
