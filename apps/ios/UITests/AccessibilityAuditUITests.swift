import XCTest

/// Runs Xcode's accessibility audit over the main screens and fails on real issues (hit areas,
/// missing descriptions, traits, element detection). Offline: it starts from a reset app, so
/// screens that need a library show their empty states and the details page is skipped.
/// Collects audit issues from the audit's handler.
private final class AuditLog: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    func append(_ line: String) {
        lock.withLock { lines.append(line) }
    }

    var text: String {
        lock.withLock { lines.joined(separator: "\n") }
    }
}

final class AccessibilityAuditUITests: XCTestCase {
    private let log = AuditLog()

    /// Audit kinds reported but not failed on, each checked by hand:
    /// - contrast: what's left is iOS' own secondary label colour ("nearly passed") and system
    ///   search fields; the app's small accent text goes through `readableAccent`.
    /// - dynamicType ("partially unsupported"): text that truncates on purpose in fixed cover
    ///   grids (the full title is in the VoiceOver label), and the few deliberately capped spots
    ///   (the reading progress ring, the floating read button, the stats card's day letters).
    /// - textClipped: cover grid titles (two lines by design) and the system search field.
    private static let ignored: XCUIAccessibilityAuditType = [.contrast, .dynamicType, .textClipped]

    override func setUp() {
        continueAfterFailure = true
    }

    private func audit(_ app: XCUIApplication, _ screen: String) throws {
        let log = log
        try app.performAccessibilityAudit { @Sendable issue in
            let element = issue.element.map { "\($0.elementType.rawValue) '\($0.label)' id=\($0.identifier)" } ?? "-"
            log.append("[\(screen)] \(issue.auditType.rawValue) \(issue.compactDescription) | \(element)")
            return Self.ignored.contains(issue.auditType)
        }
    }

    private func dump() {
        let text = log.text
        print("AUDIT-REPORT-BEGIN\n\(text)\nAUDIT-REPORT-END")
        let attachment = XCTAttachment(string: text)
        attachment.name = "audit"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testMainScreens() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-reset"]
        app.launch()
        defer { dump() }

        XCTAssertTrue(app.tabBars.buttons["Library"].waitForExistence(timeout: 10))
        sleep(2)
        try audit(app, "Library")

        let cover = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Vagabond'")).firstMatch
        if cover.waitForExistence(timeout: 5) {
            cover.tap()
            sleep(2)
            try audit(app, "Details")
            app.navigationBars.buttons.firstMatch.tap()
        }

        app.tabBars.buttons["Recents"].tap()
        sleep(1)
        try audit(app, "Recents")

        app.tabBars.buttons["Browse"].tap()
        sleep(1)
        try audit(app, "Browse")

        app.tabBars.buttons["Settings"].tap()
        sleep(1)
        try audit(app, "Settings")
        for page in ["General", "Statistics", "Download manager", "Sync"] {
            app.buttons[page].firstMatch.tap()
            sleep(1)
            try audit(app, page)
            app.navigationBars.buttons.firstMatch.tap()
            sleep(1)
        }
    }

    @MainActor
    func testOnboarding() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-reset", "-show-onboarding"]
        app.launch()
        defer { dump() }
        sleep(3)
        try audit(app, "Onboarding")
    }
}
