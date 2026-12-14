import Foundation
import Testing
@testable import MediaCore

/// Table-driven cases from `logic-cases.json`.
struct LogicCaseTests {
    private static var cases: [String: Any] {
        (try? Fixtures.json("logic-cases.json")) ?? [:]
    }

    private func items(_ key: String) -> [[String: Any]] {
        JSONValue.array(Self.cases[key]).compactMap(JSONValue.object)
    }

    @Test func sniffsContainers() {
        for item in items("sniff") {
            let url = JSONValue.string(item["url"]) ?? ""
            #expect(StreamContainer.sniff(url).rawValue == JSONValue.string(item["container"]), "\(url)")
        }
    }

    @Test func classifiesSkipTypes() {
        for case let pair as [Any] in JSONValue.array(Self.cases["skipClassify"]) {
            let raw = JSONValue.string(pair[0]) ?? ""
            #expect(SkipLogic.classify(raw)?.rawValue == JSONValue.string(pair[1]), "\(raw)")
        }
        for item in items("skipLabels") {
            let type = try? #require(SkipType(rawValue: JSONValue.string(item["type"]) ?? ""))
            guard let type else { continue }
            #expect(SkipLogic.label(type) == JSONValue.string(item["label"]))
            #expect(SkipLogic.isEnding(type) == JSONValue.bool(item["isEnding"]))
        }
    }

    private var segments: [SkipSegment] {
        items("skipSegments").compactMap { item in
            guard let type = SkipType(rawValue: JSONValue.string(item["type"]) ?? "") else { return nil }
            return SkipSegment(
                type: type,
                startMs: JSONValue.int64(item["startMs"]) ?? 0,
                endMs: JSONValue.int64(item["endMs"]) ?? 0
            )
        }
    }

    private func skipCall(
        _ item: [String: Any],
        _ call: (Int64, [SkipSegment], SkipToggles, Set<Int64>, Bool) -> SkipSegment?
    ) -> SkipSegment? {
        call(
            JSONValue.int64(item["posMs"]) ?? 0,
            segments,
            SkipToggles(
                op: JSONValue.bool(item["op"]),
                ed: JSONValue.bool(item["ed"]),
                recap: JSONValue.bool(item["recap"])
            ),
            Set(JSONValue.array(item["fired"]).compactMap(JSONValue.int64)),
            JSONValue.bool(item["resumePending"])
        )
    }

    @Test func autoSkip() {
        for item in items("autoSkip") {
            let hit = skipCall(item, SkipLogic.autoSkipAt)
            #expect(hit?.startMs == JSONValue.int64(item["expectStart"]), "\(item)")
        }
    }

    @Test func skipPill() {
        for item in items("pill") {
            let pill = skipCall(item, SkipLogic.pillSegment)
            #expect(pill?.startMs == JSONValue.int64(item["expectStart"]), "\(item)")
        }
    }

    @Test func watchedRule() {
        for item in items("watched") {
            let watched = WatchProgressPolicy.isWatched(
                positionMs: JSONValue.int64(item["posMs"]) ?? 0,
                durationMs: JSONValue.int64(item["durMs"]) ?? 0,
                endingStartMs: JSONValue.int64(item["edStartMs"]),
                threshold: JSONValue.double(item["threshold"]) ?? WatchProgressPolicy.defaultWatchedThreshold
            )
            #expect(watched == JSONValue.bool(item["expect"]), "\(item)")
        }
    }

    @Test func jumpGuard() {
        for item in items("persist") {
            let persist = WatchProgressPolicy.shouldPersist(
                positionMs: JSONValue.int64(item["posMs"]) ?? 0,
                lastGoodMs: JSONValue.int64(item["lastGoodMs"]) ?? 0,
                elapsedMs: JSONValue.int64(item["elapsedMs"]) ?? 0,
                durationMs: JSONValue.int64(item["durMs"]) ?? 0,
                userSeeked: JSONValue.bool(item["userSeek"])
            )
            #expect(persist == JSONValue.bool(item["expect"]), "\(item)")
        }
    }

    @Test func resumePosition() {
        for item in items("resume") {
            let resume = WatchProgressPolicy.resumePosition(
                savedMs: JSONValue.int64(item["savedMs"]) ?? 0,
                durationMs: JSONValue.int64(item["durMs"]) ?? 0,
                endingStartMs: JSONValue.int64(item["edStartMs"])
            )
            #expect(resume == JSONValue.int64(item["expect"]), "\(item)")
        }
    }

    @Test func nextEpisode() {
        for group in items("nextEpisode") {
            let episodes = JSONValue.array(group["episodes"]).compactMap(JSONValue.object).map { item in
                EpisodeCandidate(
                    id: JSONValue.string(item["id"]) ?? "",
                    number: JSONValue.double(item["number"]) ?? 0,
                    playable: JSONValue.bool(item["playable"]),
                    filler: JSONValue.bool(item["filler"])
                )
            }
            for case let item as [String: Any] in JSONValue.array(group["cases"]) {
                let next = NextEpisodeRule.next(
                    after: JSONValue.string(item["current"]) ?? "",
                    in: episodes,
                    skipFiller: JSONValue.bool(item["skipFiller"])
                )
                #expect(next?.id == JSONValue.string(item["expect"]), "\(item)")
            }
        }
    }

    @Test func qualityLabels() {
        for case let triple as [Any] in JSONValue.array(Self.cases["quality"]) {
            let label = JSONValue.string(triple[0])
            #expect(StreamRanker.qualityHeight(label) == JSONValue.int(triple[1]), "\(String(describing: label))")
            #expect(StreamRanker.isAuto(label) == JSONValue.bool(triple[2]), "\(String(describing: label))")
        }
    }

    @Test func ranksStreams() throws {
        let spec = try #require(JSONValue.object(Self.cases["ranker"]))
        let parse = { (key: String) in
            JSONValue.array(spec[key]).compactMap(JSONValue.object).map { item in
                MediaStream(
                    url: JSONValue.string(item["url"]) ?? "",
                    quality: JSONValue.string(item["quality"]),
                    label: JSONValue.string(item["label"]),
                    kind: StreamKind(raw: JSONValue.string(item["kind"])),
                    audioLang: JSONValue.string(item["audioLang"])
                )
            }
        }
        let lists = ["streams": parse("streams"), "kinds": parse("kindStreams")]
        for case let item as [String: Any] in JSONValue.array(spec["cases"]) {
            let prefs = try #require(JSONValue.object(item["prefs"]))
            let streams = try #require(lists[JSONValue.string(item["streams"]) ?? "streams"])
            let ranked = StreamRanker.rank(streams, preferences: StreamPreferences(
                kind: JSONValue.string(prefs["kind"]).map { StreamKind(raw: $0) },
                audioLang: JSONValue.string(prefs["audioLang"]),
                rememberedLabel: JSONValue.string(prefs["rememberedLabel"]),
                quality: JSONValue.int(prefs["quality"]),
                supportsMKV: JSONValue.bool(prefs["supportsMKV"])
            ))
            let name = JSONValue.string(item["name"]) ?? ""
            #expect(
                ranked.compactMap(\.stream.label) == JSONValue.array(item["order"]).compactMap(JSONValue.string),
                "\(name)"
            )
            #expect(
                ranked.filter { !$0.supported }.compactMap(\.stream.label)
                    == JSONValue.array(item["unsupported"]).compactMap(JSONValue.string),
                "\(name)"
            )
        }
    }
}
