import Foundation
import Testing
@testable import MediaCore

/// `contracts/fixtures/stremio-import`: the Stremio import's rules, the same cases Android passes.
struct StremioImportFixturesTests {
    typealias Rules = StremioImportRules

    private func fixture(_ name: String) throws -> [String: Any] {
        try Fixtures.json("stremio-import/\(name)")
    }

    private func cases(_ fixture: [String: Any], _ key: String = "cases") -> [[String: Any]] {
        JSONValue.array(fixture[key]).compactMap(JSONValue.object)
    }

    private func name(_ item: [String: Any]) -> String {
        JSONValue.string(item["name"]) ?? ""
    }

    private func entryJSON(_ entry: Rules.Entry) -> NSDictionary {
        var resume: Any = NSNull()
        if let value = entry.resume {
            resume = [
                "videoId": value.videoId, "positionMs": value.positionMs,
                "durationMs": value.durationMs as Any? ?? NSNull(),
            ] as [String: Any]
        }
        let json: [String: Any] = [
            "kind": entry.kind.rawValue, "stremioType": entry.stremioType,
            "imdbId": entry.imdbId as Any? ?? NSNull(), "kitsuId": entry.kitsuId as Any? ?? NSNull(),
            "stremioUrl": entry.stremioUrl as Any? ?? NSNull(), "title": entry.title,
            "year": entry.year as Any? ?? NSNull(), "poster": entry.poster as Any? ?? NSNull(),
            "addedAt": entry.addedAt, "mtime": entry.mtime, "lastWatched": entry.lastWatched as Any? ?? NSNull(),
            "watched": entry.watched as Any? ?? NSNull(), "watchedField": entry.watchedField as Any? ?? NSNull(),
            "resume": resume,
        ]
        return json as NSDictionary
    }

    @Test func libraryItems() throws {
        let fixture = try fixture("library-items.json")
        let all = cases(fixture)
        #expect(all.count == 30)
        var items: [Rules.Item] = []
        for item in all {
            let got = Rules.classify(item["item"])
            items.append(got)
            let expect = JSONValue.object(item["expect"]) ?? [:]
            switch JSONValue.string(expect["class"]) {
            case "skip":
                #expect(
                    got == .skipped(Rules.SkipReason(rawValue: JSONValue.string(expect["reason"]) ?? "") ?? .malformed),
                    "\(name(item))"
                )
            case "library":
                if case let .library(entry) = got {
                    #expect(entryJSON(entry) == (expect["entry"] as? NSDictionary), "\(name(item))")
                } else {
                    Issue.record("\(name(item)): not library")
                }
            case "history":
                if case let .history(entry) = got {
                    #expect(entryJSON(entry) == (expect["entry"] as? NSDictionary), "\(name(item))")
                } else {
                    Issue.record("\(name(item)): not history")
                }
            default:
                Issue.record("unknown class")
            }
        }
        let summary = JSONValue.object(fixture["summary"]) ?? [:]
        let got = Rules.Summary(items)
        #expect(got.library == JSONValue.int(summary["library"]))
        #expect(got.history == JSONValue.int(summary["history"]))
        let skips = (JSONValue.object(summary["skip"]) ?? [:]).mapValues { JSONValue.int($0) ?? 0 }
        #expect(Dictionary(uniqueKeysWithValues: got.skipped.map { ($0.key.rawValue, $0.value) }) == skips)
        for kind in Rules.Kind.allCases {
            #expect((got.kinds[kind] ?? 0) == JSONValue.int(summary[kind.rawValue]), "\(kind)")
        }
        #expect(got.inProgress == JSONValue.int(summary["inProgress"]))
    }

    @Test func watchedBitfield() throws {
        let all = try cases(fixture("watched-bitfield.json"))
        #expect(all.count == 16)
        for item in all {
            let videos = JSONValue.array(item["videos"]).compactMap(JSONValue.object).map {
                Rules.Video(
                    id: JSONValue.string($0["id"]) ?? "", season: JSONValue.int($0["season"]),
                    episode: JSONValue.int($0["episode"]), released: JSONValue.string($0["released"])
                )
            }
            if let sorted = item["expectSorted"] as? [String] {
                #expect(Rules.sortVideos(videos).map(\.id) == sorted, "\(name(item))")
            }
            let expect = item["expectWatched"] as? [String]
            #expect(
                Rules.decodeWatched(JSONValue.string(item["watched"]) ?? "", videos: videos) == expect,
                "\(name(item))"
            )
        }
    }

    private func local(_ value: Any?) -> Rules.Local? {
        guard let object = JSONValue.object(value) else { return nil }
        return Rules.Local(
            inLibrary: JSONValue.bool(object["inLibrary"]),
            categories: object["categories"] as? [String] ?? [],
            watched: JSONValue.bool(object["watched"]),
            watchedVideoIds: Set(object["watchedVideoIds"] as? [String] ?? []),
            resume: JSONValue.object(object["resume"]).map {
                Rules.LocalResume(
                    videoId: JSONValue.string($0["videoId"]) ?? "", positionMs: JSONValue.int64($0["positionMs"]) ?? 0,
                    durationMs: JSONValue.int64($0["durationMs"]), lastWatched: JSONValue.int64($0["lastWatched"])
                )
            }
        )
    }

    @Test func merge() throws {
        let fixture = try fixture("merge.json")
        let all = cases(fixture)
        #expect(all.count == 25)
        for item in all {
            let raw = JSONValue.object(item["imported"]) ?? [:]
            let imported = Rules.Imported(
                inLibrary: JSONValue.bool(raw["inLibrary"]),
                watched: raw["watched"] is NSNull ? nil : (raw["watched"] as? NSNumber)?.boolValue,
                watchedVideoIds: Set(raw["watchedVideoIds"] as? [String] ?? []),
                resume: JSONValue.object(raw["resume"]).map {
                    Rules.Resume(
                        videoId: JSONValue.string($0["videoId"]) ?? "",
                        positionMs: JSONValue.int64($0["positionMs"]) ?? 0,
                        durationMs: JSONValue.int64($0["durationMs"])
                    )
                },
                lastWatched: JSONValue.int64(raw["lastWatched"]),
                mtime: JSONValue.int64(raw["mtime"]) ?? 0
            )
            let opts = JSONValue.object(item["options"]) ?? [:]
            let expect = JSONValue.object(item["expect"]) ?? [:]
            let got = Rules.merge(
                local: local(item["local"]), imported: imported,
                lastImportMtime: JSONValue.int64(item["lastImportMtime"]),
                options: Rules.Options(
                    library: JSONValue.bool(opts["library"]),
                    progress: JSONValue.bool(opts["progress"])
                )
            )
            #expect(got.action.rawValue == JSONValue.string(expect["action"]), "\(name(item))")
            #expect(got.result == local(expect["result"]), "\(name(item))")
        }
        let watermarks = cases(fixture, "watermarks")
        #expect(watermarks.count == 4)
        for item in watermarks {
            let mtimes = JSONValue.array(item["mtimes"]).compactMap { JSONValue.int64($0) }
            #expect(
                Rules.watermark(previous: JSONValue.int64(item["previous"]), mtimes: mtimes)
                    == JSONValue.int64(item["expect"]), "\(name(item))"
            )
        }
    }

    @Test func addons() throws {
        let all = try cases(fixture("addons.json"))
        #expect(all.count == 8)
        for item in all {
            let installed = JSONValue.array(item["installed"]).compactMap(JSONValue.object).map {
                Rules.InstalledAddon(
                    url: JSONValue.string($0["url"]) ?? "", manifestId: JSONValue.string($0["manifestId"]) ?? ""
                )
            }
            let expect = JSONValue.object(item["expect"]) ?? [:]
            let plan = Rules.addons(collection: JSONValue.object(item["collection"]) ?? [:], installed: installed)
            let add = JSONValue.array(expect["add"]).compactMap(JSONValue.object).map {
                Rules.AddonToAdd(
                    url: JSONValue.string($0["url"]) ?? "", manifestId: JSONValue.string($0["manifestId"]) ?? "",
                    name: JSONValue.string($0["name"]) ?? "", secret: JSONValue.bool($0["secret"])
                )
            }
            let skip = JSONValue.array(expect["skip"]).compactMap(JSONValue.object).map {
                Rules.SkippedAddon(
                    url: JSONValue.string($0["url"]), manifestId: JSONValue.string($0["manifestId"]),
                    reason: Rules.AddonSkip(rawValue: JSONValue.string($0["reason"]) ?? "") ?? .malformed
                )
            }
            #expect(plan.add == add, "\(name(item))")
            #expect(plan.skip == skip, "\(name(item))")
        }
    }
}
