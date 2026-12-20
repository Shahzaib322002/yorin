import XCTest
@testable import MangaCore

final class RuntimeUpdateNoticeTests: XCTestCase {
    func testAnnouncesAnUpdateOnce() {
        XCTAssertTrue(RuntimeUpdateNotice.shouldAnnounce(old: 4, new: 5, lastAnnounced: nil))
        XCTAssertTrue(RuntimeUpdateNotice.shouldAnnounce(old: 4, new: 5, lastAnnounced: 4))
        XCTAssertFalse(RuntimeUpdateNotice.shouldAnnounce(old: 4, new: 5, lastAnnounced: 5))
    }

    func testFirstInstallAndSameVersionStaySilent() {
        XCTAssertFalse(RuntimeUpdateNotice.shouldAnnounce(old: nil, new: 5, lastAnnounced: nil))
        XCTAssertFalse(RuntimeUpdateNotice.shouldAnnounce(old: 5, new: 5, lastAnnounced: nil))
        XCTAssertFalse(RuntimeUpdateNotice.shouldAnnounce(old: 6, new: 5, lastAnnounced: nil))
    }

    func testMessage() {
        XCTAssertEqual(
            RuntimeUpdateNotice.message(version: 5),
            "Version 5 is installed. Your extensions and CloudStream repositories are kept."
        )
    }
}
