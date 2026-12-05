@testable import MediaCore
import Testing

struct TrackerImportTests {
    private func entry(
        _ title: String, alt: [String] = [], kind: TrackerImport.Kind = .manga,
        status: TrackerImport.Status = .current, id: Int64 = 1, tracker: Int = 2
    ) -> TrackerImport.Entry {
        TrackerImport.Entry(tracker: tracker, kind: kind, remoteID: id, title: title, altTitles: alt, status: status)
    }

    @Test func statusMapping() {
        #expect(TrackerImport.Status(aniList: "REPEATING") == .current)
        #expect(TrackerImport.Status(aniList: "PLANNING") == .planning)
        #expect(TrackerImport.Status(aniList: "nope") == nil)
        #expect(TrackerImport.Status(myAnimeList: "plan_to_read") == .planning)
        #expect(TrackerImport.Status(myAnimeList: "on_hold") == .paused)
        #expect(TrackerImport.Status.current.category(for: .manga) == "Reading")
        #expect(TrackerImport.Status.planning.category(for: .manga) == "Plan to read")
        #expect(TrackerImport.Status.paused.category(for: .manga) == "Paused")
        #expect(TrackerImport.Status.current.category(for: .anime) == "Watching")
        #expect(TrackerImport.Status.planning.category(for: .show) == "Plan to watch")
        #expect(TrackerImport.Status.paused.category(for: .anime) == "On hold")
        #expect(TrackerImport.Status.dropped.category(for: .movie) == "Dropped")
    }

    @Test func firstSourceWithAGoodMatchWins() {
        let wanted = entry("Shingeki no Kyojin", alt: ["Attack on Titan", "進撃の巨人"])
        let candidates = [
            TrackerImport.Candidate(sourceIndex: 0, title: "Attack on Titan: Before the Fall", key: "a"),
            TrackerImport.Candidate(sourceIndex: 1, title: "Attack on Titan", key: "b"),
            TrackerImport.Candidate(sourceIndex: 2, title: "Shingeki no Kyojin", key: "c"),
        ]
        #expect(TrackerImport.bestMatch(for: wanted, among: candidates)?.key == "b")
        #expect(TrackerImport.bestMatch(for: wanted, among: Array(candidates.prefix(1))) == nil)
    }

    @Test func bestResultWithinTheSource() {
        let wanted = entry("Kaguya-sama: Love is War")
        let candidates = [
            TrackerImport.Candidate(sourceIndex: 3, title: "Kaguya-sama wa Kokurasetai", key: "x"),
            TrackerImport.Candidate(sourceIndex: 3, title: "Kaguya sama Love is War", key: "y"),
        ]
        #expect(TrackerImport.bestMatch(for: wanted, among: candidates)?.key == "y")
    }

    @Test func sequelsDoNotMatch() {
        let wanted = entry("One Punch Man 2")
        #expect(!TrackerImport.matchesLibraryTitle(wanted, title: "One Punch Man"))
        #expect(TrackerImport.matchesLibraryTitle(entry("Berserk"), title: "berserk"))
    }

    @Test func dedupeAcrossTrackersAndStatusFilter() {
        let entries = [
            entry("Berserk", id: 1, tracker: 2),
            entry("Berserk", id: 9, tracker: 1),
            entry("Berserk", kind: .anime, id: 1, tracker: 2),
            entry("Monster", status: .dropped, id: 2),
            entry("Vagabond", status: .planning, id: 3),
        ]
        let result = TrackerImport.deduplicated(entries, statuses: [.current, .planning])
        #expect(result.map(\.remoteID) == [1, 1, 3])
        #expect(result.first?.tracker == 2)
        #expect(TrackerImport.counts(entries)[.manga]?[.current] == 2)
        #expect(TrackerImport.counts(entries)[.anime]?[.current] == 1)
    }

    @Test func progressNeverLowered() {
        let chapters: [(id: Int64, number: Double, read: Bool)] = [
            (1, 1, false), (2, 2, true), (3, 3, false), (4, 3.5, false), (5, -1, false),
        ]
        #expect(TrackerImport.chaptersToMarkRead(chapters, progress: 3) == [1, 3])
        #expect(TrackerImport.chaptersToMarkRead(chapters, progress: 0).isEmpty)
        #expect(TrackerImport.mergedProgress(local: 12, remote: 5) == 12)
    }
}
