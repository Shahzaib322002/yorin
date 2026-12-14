import CryptoKit
import Foundation
import Testing
@testable import NovelCore

struct BookFileDetectorTests {
    @Test func replaysTheSignatureCases() throws {
        let fixture = try NovelFixtures.json("bookfiles/signature-cases.json")
        let cases = try #require(fixture["cases"] as? [[String: Any]])
        #expect(!cases.isEmpty)
        for item in cases {
            let file = item["file"] as? String ?? ""
            let expected = item["expected"] as? String ?? ""
            let data = try NovelFixtures.data("bookfiles/\(file)")
            if let sha = item["sha256"] as? String {
                #expect(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == sha, "\(file) sha256")
            }
            let url = NovelFixtures.root.appendingPathComponent("bookfiles/\(file)")
            for result in [BookFileDetector.detect(fileAt: url), BookFileDetector.detect(data)] {
                switch result {
                case let .success(format): #expect(format.rawValue == expected, "\(file)")
                case let .failure(reason): #expect(expected == "reject:\(reason.rawValue)", "\(file)")
                }
            }
        }
    }

    @Test func hintsAndMissingFiles() {
        #expect(BookFileDetector.Format(hint: " AZW3 ") == .mobi)
        #expect(BookFileDetector.Format(hint: "fb2.zip") == .fb2Zip)
        #expect(BookFileDetector.Format(hint: "exe") == nil)
        #expect(BookFileDetector.Format(hint: nil) == nil)
        let missing = NovelFixtures.root.appendingPathComponent("bookfiles/none.epub")
        #expect(BookFileDetector.detect(fileAt: missing) == .failure(.unknown))
        #expect(BookFileDetector.detect(Data()) == .failure(.unknown))
        // A character cut by the 4096 limit is still text.
        let cut = Data(repeating: 0x61, count: 4095) + Data([0xC3])
        #expect(BookFileDetector.detect(cut) == .success(.txt))
    }
}
