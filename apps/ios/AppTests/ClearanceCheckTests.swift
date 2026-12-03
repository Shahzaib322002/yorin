import Foundation
import Testing
@testable import Tachiyomi

/// The Cloudflare check closes only once the site sets a clearance during this visit.
struct ClearanceCheckTests {
    func cookie(_ value: String, domain: String = ".kagane.moe", name: String = "cf_clearance") -> HTTPCookie {
        HTTPCookie(properties: [.name: name, .value: value, .domain: domain, .path: "/"])!
    }

    @Test func anOldClearanceDoesNotCountAsPassing() {
        let old = [cookie("expired")]
        let stale = ClearanceCheck.values(in: old, host: "kagane.moe")
        #expect(!ClearanceCheck.hasNewClearance(in: old, host: "kagane.moe", stale: stale))
    }

    @Test func aReplacedClearanceCounts() {
        let stale = ClearanceCheck.values(in: [cookie("expired")], host: "kagane.moe")
        #expect(ClearanceCheck.hasNewClearance(in: [cookie("fresh")], host: "kagane.moe", stale: stale))
    }

    @Test func aFirstClearanceCounts() {
        #expect(ClearanceCheck.hasNewClearance(in: [cookie("fresh")], host: "kagane.moe", stale: []))
    }

    @Test func otherSitesAndCookiesAreIgnored() {
        let cookies = [cookie("fresh", domain: ".example.com"), cookie("x", name: "session")]
        #expect(!ClearanceCheck.hasNewClearance(in: cookies, host: "kagane.moe", stale: []))
    }
}
