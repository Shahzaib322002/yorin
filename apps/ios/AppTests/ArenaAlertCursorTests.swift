import Foundation
import Testing
@testable import Tachiyomi

/// README v6 "No repeats": the exact cursor, the seen set and one message per type.
struct ArenaAlertCursorTests {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private func reaction(
        _ who: String,
        _ emoji: String = "🔥",
        client: String = "c1",
        stamp: String,
        at offset: TimeInterval = 0
    ) -> FeedReaction {
        FeedReaction(
            ownerID: "me", clientID: client, reactorID: who, emoji: emoji, createdAt: base.addingTimeInterval(offset),
            read: EmbeddedRead(seriesTitle: "One Piece", chapterNumber: 40, chapterName: nil),
            createdAtText: stamp
        )
    }

    private func comment(_ id: String, _ who: String, client: String = "c1", stamp: String) -> FeedComment {
        FeedComment(
            id: id, ownerID: "me", clientID: client, authorID: who, body: "so good", createdAt: base,
            read: EmbeddedRead(seriesTitle: "One Piece", chapterNumber: 40), createdAtText: stamp
        )
    }

    @Test func stampsKeepMicrosecondsAndEndInZ() {
        #expect(AlertStamp.normalize("2026-11-11T10:00:00.123456+00:00") == "2026-11-11T10:00:00.123456Z")
        #expect(AlertStamp.normalize("2026-11-11 10:00:00.123456+00") == "2026-11-11T10:00:00.123456Z")
        // A "+" that already turned into a space.
        #expect(AlertStamp.normalize("2026-11-11T10:00:00.123456 00:00") == "2026-11-11T10:00:00.123456Z")
        #expect(AlertStamp.normalize("2026-11-11T10:00:00.5Z") == "2026-11-11T10:00:00.500000Z")
        #expect(AlertStamp.normalize("2026-11-11T10:00:00") == "2026-11-11T10:00:00.000000Z")
        #expect(AlertStamp.normalize("2026-11-11T12:30:00.000001+02:30") == "2026-11-11T10:00:00.000001Z")
        #expect(AlertStamp.normalize("2026-11-11T00:15:00.1-01:00") == "2026-11-11T01:15:00.100000Z")
        #expect(AlertStamp.normalize("2026-01-01T00:00:00.9999999+01:00") == "2025-12-31T23:00:00.999999Z")
        #expect(AlertStamp.normalize("yesterday") == nil)
    }

    @Test func stampsRoundTripAndOrderAsText() throws {
        let made = AlertStamp.make(Date(timeIntervalSince1970: 1_800_000_000.25))
        #expect(made == "2027-01-15T08:00:00.250000Z")
        #expect(AlertStamp.normalize(made) == made)
        let parsed = try #require(FriendsJSON.parseDate(made))
        #expect(abs(parsed.timeIntervalSince1970 - 1_800_000_000.25) < 0.001)
        #expect(AlertStamp.newest("2026-11-11T10:00:00.123456Z", [
            "2026-11-11T10:00:00.123457+00:00", "2026-11-11T09:59:59.999999+00:00", nil,
        ]) == "2026-11-11T10:00:00.123457Z")
        #expect(AlertStamp.newest("2026-11-11T10:00:00.123456Z", ["2026-11-11T10:00:00.123+00:00"])
            == "2026-11-11T10:00:00.123456Z")
        #expect(AlertStamp.filter("2026-11-11T10:00:00.123456+00:00") == "gt.2026-11-11T10:00:00.123456Z")
        #expect(FriendsClient.encodePlus("created_at=gt.2026+00:00") == "created_at=gt.2026%2B00:00")
    }

    @Test func theSameRowsAreAnnouncedOnce() {
        let rows = [
            reaction("riku", stamp: "2026-11-11T10:00:00.123456+00:00"),
            reaction("riku", stamp: "2026-11-11T10:00:00.123456+00:00"),
        ]
        let start = SocialAlertState(cursor: "2026-11-11T09:00:00.000000Z")
        let first = SocialAlerts.check(reactions: rows, comments: [], state: start, names: ["riku": "Riku"])
        #expect(first.messages == ["Riku reacted 🔥 to One Piece Ch. 40"])
        #expect(first.state.cursor == "2026-11-11T10:00:00.123456Z")
        #expect(first.state.seen == ["r|me|c1|riku|🔥"])
        // A server that sends the same row again (any cursor slip) posts nothing.
        let second = SocialAlerts.check(reactions: rows, comments: [], state: first.state, names: [:])
        #expect(second.messages.isEmpty)
        #expect(second.state == first.state)
        // Another emoji from the same person is news.
        let third = SocialAlerts.check(
            reactions: [reaction("riku", "😂", stamp: "2026-11-11T10:01:00.000001+00:00")],
            comments: [comment("k1", "anna", stamp: "2026-11-11T10:02:00+00:00")],
            state: second.state,
            names: ["riku": "Riku", "anna": "Anna"]
        )
        #expect(third.messages == [
            "Riku reacted 😂 to One Piece Ch. 40",
            "Anna commented on One Piece Ch. 40: “so good”",
        ])
        #expect(third.state.cursor == "2026-11-11T10:02:00.000000Z")
        #expect(third.state.seen.contains("c|k1"))
    }

    @Test func theSeenSetKeepsTheNewest() {
        var state = SocialAlertState(cursor: nil)
        state.remember((0 ..< 310).map { "c|\($0)" })
        state.remember(["c|309", "c|new"])
        #expect(state.seen.count == SocialAlertState.seenLimit)
        #expect(state.seen.first == "c|11")
        #expect(state.seen.last == "c|new")
    }

    @Test func oneMessagePerTypePerCheck() {
        let names = ["riku": "Riku", "anna": "Anna", "omar": "Omar", "lea": "Lea"]
        let five = (0 ..< 5).map { reaction("riku", client: "c\($0)", stamp: "2026-11-11T10:00:0\($0)Z") }
        #expect(SocialAlerts.messages(reactions: five, comments: [], names: names)
            == ["Riku reacted to 5 of your reads"])
        let mixed = [
            reaction("anna", client: "c1", stamp: "x", at: 1),
            reaction("riku", client: "c2", stamp: "x", at: 3),
            reaction("omar", client: "c3", stamp: "x", at: 2),
            reaction("lea", client: "c1", stamp: "x", at: 0),
        ]
        #expect(SocialAlerts.messages(reactions: mixed, comments: [], names: names)
            == ["Riku and 3 others reacted to 3 of your reads"])
        let pair = [reaction("anna", stamp: "x", at: 1), reaction("riku", "😂", stamp: "x", at: 2)]
        #expect(SocialAlerts.messages(reactions: pair, comments: [], names: names)
            == ["Riku and Anna reacted to One Piece Ch. 40"])
        let comments = [comment("a", "anna", stamp: "x"), comment("b", "anna", client: "c2", stamp: "x")]
        #expect(SocialAlerts.messages(reactions: [], comments: comments, names: names)
            == ["Anna commented on 2 of your reads"])
        #expect(OvertakeAlerts.capped(["Riku just passed you", "Anna just passed you", "Omar too"])
            == ["Riku just passed you (+2 more)"])
        #expect(OvertakeAlerts.capped(["Riku just passed you"]) == ["Riku just passed you"])
        #expect(OvertakeAlerts.capped([]).isEmpty)
    }

    @Test func arenaAlertsAreQuietInTheForeground() {
        #expect(ArenaNotifier.isArenaAlert(identifier: "arena-social-1-0", userInfo: [:]))
        #expect(ArenaNotifier.isArenaAlert(identifier: "x", userInfo: [ArenaNotifier.kindKey: "overtake"]))
        #expect(!ArenaNotifier.isArenaAlert(identifier: "library-update", userInfo: [:]))
        #expect(!ArenaNotifier.isArenaAlert(identifier: "source-health-1", userInfo: [:]))
    }

    @Test func theAlertStateIsSaved() throws {
        let old = try JSONEncoder().encode(ArenaSocialCache(alertCursor: base))
        #expect(try JSONDecoder().decode(ArenaSocialCache.self, from: old).alerts == nil)
        let saved = try JSONEncoder().encode(ArenaSocialCache(alerts: SocialAlertState(cursor: "s", seen: ["c|1"])))
        #expect(try JSONDecoder().decode(ArenaSocialCache.self, from: saved).alerts?.seen == ["c|1"])
    }
}
