#if DEBUG
    import Foundation

    /// Made-up Arena data for looking at the screens without a backend (`-friends-demo`, plus
    /// `-friends-demo-trio` for a third player). Everything is relative to now: the Arena opened
    /// six days ago, two challenges are running, two are finished and one is coming up.
    actor DemoFriendsService: FriendsService {
        private struct Player {
            let id: String
            let name: String
            let app: String
            let title: String?
            /// Chapters per day, today first.
            let days: [Int]
            let secondsPerChapter: Int
        }

        private var me: FriendsProfile? = FriendsProfile(
            id: "me",
            displayName: "Kai",
            avatarURL: nil,
            app: FriendsProfile.appName,
            title: "🔥 Streak Master"
        )
        private let zone = TimeZone.current
        private let opened: Date
        private let league: FriendsLeague
        private let players: [Player]
        private let series = [
            ("One Piece", "Action"), ("Frieren", "Fantasy"), ("Blue Lock", "Sports"),
            ("Dandadan", "Comedy"), ("Kaguya-sama", "Romance"), ("Chainsaw Man", "Action"),
        ]

        init(trio: Bool = false) {
            let calendar = LeagueCalendar.calendar(TimeZone.current)
            let today = calendar.startOfDay(for: Date())
            opened = calendar.date(byAdding: .hour, value: 10, to: calendar.date(
                byAdding: .day,
                value: -6,
                to: today
            ) ?? today) ?? today
            league = FriendsLeague(
                id: Arena.leagueID,
                name: "The Reading Arena",
                inviteCode: "ARENA1",
                timezone: TimeZone.current.identifier,
                createdBy: nil,
                createdAt: opened
            )
            var players = [
                Player(
                    id: "me", name: "Kai", app: FriendsProfile.appName, title: "🔥 Streak Master",
                    days: [4, 13, 15, 10, 18, 13, 11], secondsPerChapter: 330
                ),
                Player(
                    id: "milo", name: "Milo", app: "mihon", title: "📚 Binge Lord",
                    days: [3, 13, 7, 10, 15, 14, 4], secondsPerChapter: 280
                ),
            ]
            if trio {
                players.append(Player(
                    id: "ana", name: "Ana", app: "mihon", title: nil,
                    days: [2, 5, 6, 0, 9, 3, 7], secondsPerChapter: 400
                ))
            }
            self.players = players
        }

        func userID() -> String? {
            me?.id
        }

        func signUp() -> String {
            "me"
        }

        func signOut() {
            me = nil
        }

        func profile(id _: String) -> FriendsProfile? {
            me
        }

        func saveProfile(_ profile: FriendsProfile) -> FriendsProfile {
            me = profile
            return profile
        }

        func uploadAvatar(jpeg _: Data) -> String {
            "https://example.com/avatar.jpg"
        }

        func leagues() -> [FriendsLeague] {
            [league]
        }

        func members(league _: String) -> [MemberRow] {
            players.map { MemberRow(userID: $0.id, joinedAt: opened) }
        }

        func leave(league _: String) {}

        func uploadReads(_: [ReadRow]) {}

        // MARK: Challenges

        private func at(days: Int, hours: Int = 0) -> Date {
            let calendar = LeagueCalendar.calendar(zone)
            let today = calendar.startOfDay(for: Date())
            let day = calendar.date(byAdding: .day, value: days, to: today) ?? today
            return calendar.date(byAdding: .hour, value: hours, to: day) ?? day
        }

        func challenges() -> [Challenge] {
            [
                Challenge(
                    id: 90, title: "Opening Night", emoji: "🌙",
                    description: "Most chapters read between midnight and 5 AM.",
                    metric: .night, genre: nil, startsAt: opened, endsAt: at(days: -4)
                ),
                Challenge(
                    id: 91, title: "Weekend Warrior", emoji: "🛡️",
                    description: "Most chapters on Saturday and Sunday.",
                    metric: .weekend, genre: nil, startsAt: at(days: -4), endsAt: at(days: -2)
                ),
                Challenge(
                    id: 1, title: "Grand Opening", emoji: "🎉",
                    description: "The Arena opens! Most chapters before Monday wins the first trophy.",
                    metric: .chapters, genre: nil, startsAt: opened, endsAt: at(days: 2, hours: 7)
                ),
                Challenge(
                    id: 900, title: "Fantasy Frenzy", emoji: "🐉",
                    description: "Special: most Fantasy chapters.",
                    metric: .genre, genre: "Fantasy", startsAt: at(days: -1), endsAt: at(days: 9)
                ),
                Challenge(
                    id: 100, title: "Chapter Sprint", emoji: "🏃",
                    description: "Most chapters this week.",
                    metric: .chapters, genre: nil, startsAt: at(days: 2, hours: 7), endsAt: at(days: 9, hours: 7)
                ),
            ]
        }

        func challengeBoard(id: Int) -> [ChallengeScore] {
            let scores: [String: Double] = switch id {
            case 90: ["me": 14, "milo": 6, "ana": 2]
            case 91: ["me": 9, "milo": 15, "ana": 11]
            case 1: ["me": 75, "milo": 66, "ana": 32]
            case 900: ["me": 9, "milo": 11, "ana": 4]
            default: [:]
            }
            return players.map { ChallengeScore(userID: $0.id, score: scores[$0.id] ?? 0) }
        }

        // MARK: Reads

        /// The days in `from…to` since the Arena opened, as days-ago offsets.
        private func days(from: Date, to: Date) -> [Int] {
            let calendar = LeagueCalendar.calendar(zone)
            let today = calendar.startOfDay(for: Date())
            var day = calendar.startOfDay(for: max(from, calendar.startOfDay(for: opened)))
            var result: [Int] = []
            while day < min(to, Date()), result.count < 400 {
                if day >= from || calendar.isDate(day, inSameDayAs: from) {
                    result.append(calendar.dateComponents([.day], from: day, to: today).day ?? 0)
                }
                day = calendar.date(byAdding: .day, value: 1, to: day) ?? to
            }
            return result.filter { $0 >= 0 && $0 < 7 }
        }

        private func chapters(_ player: Player, _ ago: Int) -> Int {
            ago < player.days.count ? player.days[ago] : 0
        }

        private func seriesCount(_ player: Player, _ ago: Int) -> Int {
            min(chapters(player, ago), 2 + (ago + player.id.count) % 2)
        }

        func daily(league _: String, from: Date, to: Date) -> [DailyRow] {
            let calendar = LeagueCalendar.calendar(zone)
            let today = calendar.startOfDay(for: Date())
            return days(from: from, to: to).flatMap { ago in
                players.compactMap { player -> DailyRow? in
                    let count = chapters(player, ago)
                    guard count > 0, let day = calendar.date(byAdding: .day, value: -ago, to: today) else { return nil }
                    return DailyRow(
                        userID: player.id,
                        day: LeagueCalendar.dayKey(day, zone: zone),
                        chapters: count,
                        seconds: count * player.secondsPerChapter
                    )
                }
            }
        }

        func board(league _: String, from: Date, to: Date) -> [BoardEntry] {
            let span = days(from: from, to: to)
            return players.enumerated().map { index, player in
                let total = span.reduce(0) { $0 + chapters(player, $1) }
                let distinct = min(span.reduce(0) { $0 + seriesCount(player, $1) }, 4 + span.count)
                var genres: [String: Int] = [:]
                var top: [TopSeries] = []
                for (offset, item) in series.enumerated() where (offset + index) % 3 != 0 {
                    let share = max(total * (6 - offset) / 16, 0)
                    genres[item.1, default: 0] += share
                    if share > 0 {
                        top.append(TopSeries(
                            key: item.0,
                            title: item.0,
                            cover: nil,
                            chapters: share,
                            seconds: share * 300
                        ))
                    }
                }
                return BoardEntry(
                    userID: player.id,
                    displayName: player.id == "me" ? me?.displayName ?? player.name : player.name,
                    avatarURL: nil,
                    title: player.id == "me" ? me?.title : player.title,
                    app: player.app,
                    chapters: total,
                    seconds: total * player.secondsPerChapter,
                    series: distinct,
                    genres: genres,
                    topSeries: Array(top.sorted { $0.chapters > $1.chapters }.prefix(5))
                )
            }
        }

        func hours(league _: String, from: Date, to: Date) -> [HourRow] {
            var rows: [String: [Int: Int]] = [:]
            for ago in days(from: from, to: to) {
                for player in players {
                    var left = chapters(player, ago)
                    guard left > 0 else { continue }
                    let early = player.id == "me" ? (ago % 3 == 0 ? 1 : 2) : (ago % 2 == 0 ? 1 : 0)
                    let night = player.id == "me" ? (ago % 2 == 1 ? 2 : 0) : (ago % 3 == 1 ? 1 : 0)
                    for (hour, count) in [(7, early), (1, night)] where count > 0 && left > 0 {
                        rows[player.id, default: [:]][hour, default: 0] += min(count, left)
                        left -= min(count, left)
                    }
                    rows[player.id, default: [:]][player.id == "me" ? 21 : 23, default: 0] += left
                }
            }
            return rows.flatMap { id, hours in hours.map { HourRow(userID: id, hour: $0.key, chapters: $0.value) } }
        }

        func feed(league _: String, limit: Int) -> [FeedRow] {
            (0 ..< min(limit, 8)).map { index in
                FeedRow(
                    userID: players[index % players.count].id,
                    readAt: Date().addingTimeInterval(-Double(index * index + 1) * 600),
                    seriesTitle: series[index % series.count].0,
                    coverURL: nil,
                    chapterName: nil,
                    chapterNumber: Double(40 + index * 3),
                    sourceName: "MangaDex"
                )
            }
        }
    }

    /// v5 demo data: library stats for everyone and a few days of activity per player.
    extension DemoFriendsService: ArenaExtrasService {
        func ownReads() -> [ServerRead] {
            []
        }

        func deleteReads(clientIDs _: [String]) {}
        func saveStats(_: LibraryStatsPayload) {}

        func stats(users: [String]) -> [ProfileStatsRow] {
            users.map { user in
                var stats = LibraryStatsPayload()
                stats.libraryCount = user == "me" ? 84 : 132
                stats.completedCount = 12
                stats.startedCount = 61
                stats.localCount = 3
                stats.chaptersTotal = 6420
                stats.chaptersRead = 3315
                stats.chaptersDownloaded = 412
                stats.readSeconds = 912_000
                stats.trackedCount = 40
                stats.meanScore = 8.1
                stats.trackersUsed = 2
                stats.topGenres = ["Action", "Fantasy", "Comedy", "Romance", "Drama"].enumerated()
                    .map { NamedCount(name: $0.element, count: 40 - $0.offset * 7) }
                stats.topSources = [NamedCount(name: "MangaDex", count: 50), NamedCount(name: "Comick", count: 21)]
                stats.app = user == "me" ? FriendsProfile.appName : "mihon"
                stats.appVersion = user == "me" ? "1.0" : "0.19.3"
                return ProfileStatsRow(userID: user, stats: stats, updatedAt: Date().addingTimeInterval(-300))
            }
        }

        func playerFeed(user: String, before: Date?, limit: Int) -> [FeedRow] {
            let start = before ?? Date()
            return (1 ... min(limit, 24)).map { index in
                FeedRow(
                    userID: user,
                    readAt: start.addingTimeInterval(-Double(index) * 5400),
                    seriesTitle: series[index % series.count].0,
                    chapterNumber: Double(100 + index),
                    sourceName: "MangaDex",
                    durationS: 240 + index * 30
                )
            }
        }
    }
#endif
