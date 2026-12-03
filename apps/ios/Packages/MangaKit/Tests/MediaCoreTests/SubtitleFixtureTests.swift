import Foundation
import Testing
@testable import MediaCore

struct SubtitleFixtureTests {
    private static var expected: [String: Any] {
        (try? Fixtures.json("subtitles/expected.json")) ?? [:]
    }

    private static var fileNames: [String] {
        (JSONValue.object(expected["files"]) ?? [:]).keys.sorted()
    }

    @Test(arguments: fileNames)
    func parsesFixture(_ name: String) throws {
        let spec = try #require(JSONValue.object(JSONValue.object(Self.expected["files"])?[name]))
        let document = try SubtitleParser.parse(data: Fixtures.data("subtitles/\(name)"))
        #expect(document.format.rawValue == JSONValue.string(spec["format"]))
        let cues = JSONValue.array(spec["cues"]).compactMap(JSONValue.object).map { cue in
            SubtitleCue(
                startMs: JSONValue.int64(cue["startMs"]) ?? -1,
                endMs: JSONValue.int64(cue["endMs"]) ?? -1,
                text: JSONValue.string(cue["text"]) ?? "",
                top: JSONValue.bool(cue["top"])
            )
        }
        #expect(document.cues == cues)
    }

    @Test func cueIndexQueries() throws {
        let spec = try #require(JSONValue.object(Self.expected["cueIndex"]))
        let file = try #require(JSONValue.string(spec["file"]))
        let index = try CueIndex(cues: SubtitleParser.parse(data: Fixtures.data("subtitles/\(file)")).cues)
        for case let query as [String: Any] in JSONValue.array(spec["queries"]) {
            let texts = index.active(
                atMs: JSONValue.int64(query["atMs"]) ?? 0,
                delayMs: JSONValue.int64(query["delayMs"]) ?? 0,
                skew: JSONValue.double(query["skew"]) ?? 1
            ).map(\.text)
            #expect(texts == JSONValue.array(query["texts"]).compactMap(JSONValue.string), "\(query)")
        }
    }

    @Test func twoTapSync() throws {
        let spec = try #require(JSONValue.object(Self.expected["cueIndex"]))
        for case let item as [String: Any] in JSONValue.array(spec["sync"]) {
            let solved = SubtitleSync.solve(
                cueAMs: JSONValue.int64(item["cueAMs"]) ?? 0,
                tapAMs: JSONValue.int64(item["tapAMs"]) ?? 0,
                cueBMs: JSONValue.int64(item["cueBMs"]) ?? 0,
                tapBMs: JSONValue.int64(item["tapBMs"]) ?? 0
            )
            #expect(solved.delayMs == JSONValue.int64(item["delayMs"]))
            #expect(abs(solved.skew - (JSONValue.double(item["skew"]) ?? 0)) < 1e-9)
        }
    }

    @Test func windows1252FallbackOnlyWhenNotUTF8() {
        #expect(SubtitleEncoding.decode(Data([0x63, 0x61, 0x66, 0xC3, 0xA9])) == "café")
        #expect(SubtitleEncoding.decode(Data([0x63, 0x61, 0x66, 0xE9])) == "café")
        #expect(SubtitleEncoding.decode(Data([0x80, 0x81])) == "€\u{81}")
    }
}

struct HLSFixtureTests {
    private static var expected: [String: Any] {
        (try? Fixtures.json("hls/expected.json")) ?? [:]
    }

    @Test(arguments: ["master.m3u8", "media.m3u8"])
    func parsesPlaylist(_ name: String) throws {
        let spec = try #require(JSONValue.object(Self.expected[name]))
        let playlist = try HLSMasterParser.parse(
            Fixtures.text("hls/\(name)"),
            baseURL: #require(JSONValue.string(spec["baseUrl"]))
        )
        #expect(playlist.isMaster == JSONValue.bool(spec["isMaster"]))
        let variants = JSONValue.array(spec["variants"]).compactMap(JSONValue.object).map { item in
            HLSVariant(
                url: JSONValue.string(item["url"]) ?? "",
                bandwidth: JSONValue.int(item["bandwidth"]) ?? 0,
                averageBandwidth: JSONValue.int(item["averageBandwidth"]),
                width: JSONValue.int(item["width"]),
                height: JSONValue.int(item["height"]),
                codecs: JSONValue.string(item["codecs"]),
                frameRate: JSONValue.double(item["frameRate"]),
                audioGroup: JSONValue.string(item["audioGroup"]),
                subtitleGroup: JSONValue.string(item["subtitleGroup"])
            )
        }
        #expect(playlist.variants == variants)
        #expect(playlist.variants.map(\.qualityLabel) == JSONValue.array(spec["variants"]).compactMap {
            JSONValue.string(JSONValue.object($0)?["qualityLabel"])
        })
        #expect(playlist.audio == renditions(spec["audio"]))
        #expect(playlist.subtitles == renditions(spec["subtitles"]))
    }

    private func renditions(_ value: Any?) -> [HLSRendition] {
        JSONValue.array(value).compactMap(JSONValue.object).map { item in
            HLSRendition(
                groupId: JSONValue.string(item["groupId"]) ?? "",
                name: JSONValue.string(item["name"]) ?? "",
                language: JSONValue.string(item["language"]),
                url: JSONValue.string(item["url"]),
                isDefault: JSONValue.bool(item["isDefault"]),
                autoselect: JSONValue.bool(item["autoselect"]),
                channels: JSONValue.int(item["channels"])
            )
        }
    }
}
