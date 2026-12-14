import Foundation
import NovelCore
import Testing

struct NovelIDsTests {
    @Test func sourceIDsMatchTheFixture() throws {
        let cases = try #require(NovelFixtures.json("ids.json")["sourceIds"] as? [[String: Any]])
        #expect(cases.count >= 8)
        for item in cases {
            let key = try #require(item["key"] as? String)
            let expected = try #require(Int64(item["sourceId"] as? String ?? ""))
            #expect(NovelIDs.sourceID(forKey: key) == expected, "\(item["name"] ?? key)")
            let inputs = item["inputs"] as? [String: String] ?? [:]
            switch item["kind"] as? String {
            case "lnreader": #expect(NovelIDs.lnreaderSourceID(pluginID: inputs["pluginId"] ?? "") == expected)
            case "local": #expect(NovelIDs.localSourceID == expected)
            case "gutenberg": #expect(NovelIDs.gutenbergSourceID == expected)
            case "tracker": #expect(NovelIDs.trackerSourceID == expected)
            case "opds":
                #expect(NovelIDs
                    .opdsSourceID(serverURL: inputs["serverURL"] ?? "", user: inputs["user"] ?? "") == expected)
            default: break
            }
        }
    }

    @Test func stremioAnchor() {
        #expect(NovelIDs.sourceID(forKey: "stremio/all/1") == 8_425_771_932_667_600_381)
    }

    @Test func localBookURLs() throws {
        let cases = try #require(NovelFixtures.json("ids.json")["localBookUrls"] as? [[String: Any]])
        for item in cases {
            let data: Data = if let file = item["file"] as? String {
                try NovelFixtures.data(file)
            } else {
                Data((item["bytesUtf8"] as? String ?? "").utf8)
            }
            #expect(NovelIDs.localBookURL(fileData: data) == item["url"] as? String, "\(item["name"] ?? "")")
        }
    }

    @Test func itemAndUnitKeys() throws {
        let json = try NovelFixtures.json("ids.json")
        for item in try #require(json["itemKeys"] as? [[String: Any]]) {
            let sourceID = try #require(Int64(item["sourceId"] as? String ?? ""))
            let url = try #require(item["url"] as? String)
            let key = NovelIDs.itemKey(sourceID: sourceID, url: url)
            #expect(key == item["itemKey"] as? String)
            let parsed = try #require(NovelIDs.parseItemKey(key))
            #expect(parsed.sourceID == sourceID)
            #expect(parsed.url == url)
        }
        for item in try #require(json["unitKeys"] as? [[String: Any]]) {
            #expect(NovelIDs.unitKey(chapterURL: item["chapterUrl"] as? String ?? "") == item["unitKey"] as? String)
        }
        #expect(NovelIDs.parseItemKey("manga:1:x") == nil)
        #expect(NovelIDs.parseItemKey("novel:x:y") == nil)
    }
}
