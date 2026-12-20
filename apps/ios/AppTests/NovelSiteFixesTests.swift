import NovelCore
import XCTest
@testable import Tachiyomi

@MainActor
final class NovelSiteFixesTests: XCTestCase {
    func testNovelListOffersNoOnHold() {
        XCTAssertFalse(NovelTrackingManager.statuses(for: .novelList).contains(.onHold))
        XCTAssertTrue(NovelTrackingManager.statuses(for: .novelUpdates).contains(.onHold))
    }

    func testNeedsLoginExpiresTheLogin() async {
        var expired: [TrackerID] = []
        do {
            _ = try await NovelTrackingManager.siteCall(.novelList, expire: { expired.append($0) }) {
                throw NovelSiteError.needsLogin("NovelList")
            } as Int
            XCTFail("should throw")
        } catch let TrackerError.loginExpired(tracker) {
            XCTAssertEqual(tracker, .novelList)
        } catch {
            XCTFail("\(error)")
        }
        XCTAssertEqual(expired, [.novelList])
    }

    func testOtherErrorsPassThrough() async {
        var expired: [TrackerID] = []
        do {
            _ = try await NovelTrackingManager.siteCall(.novelUpdates, expire: { expired.append($0) }) {
                throw NovelSiteError.http(500)
            } as Int
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error as? NovelSiteError, .http(500))
        }
        XCTAssertTrue(expired.isEmpty)
    }
}
