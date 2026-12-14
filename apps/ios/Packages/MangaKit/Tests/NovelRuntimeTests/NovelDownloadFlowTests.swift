import Foundation
import Testing
@testable import NovelRuntime

/// Mirrors `apps/desktop/src/lib/novels/downloadFlow.test.ts`.
private let checkURL = URL(string: "https://files.example/dl/new")!

private struct Boom: Error {
    var message: String
    var challenge: URL?
    var cancelled = false
}

private final class Script: @unchecked Sendable {
    private let lock = NSLock()
    private var runs: [Result<String, Boom>]
    private var hidden: [Bool]
    private var visible: [Bool]
    private(set) var log: [String] = []
    private(set) var steps: [NovelDownloadFlow<String>.Step] = []
    private(set) var traces: [String] = []
    private var live = 0
    private(set) var maxLive = 0

    init(_ runs: [Result<String, Boom>], hidden: [Bool] = [], visible: [Bool] = []) {
        self.runs = runs
        self.hidden = hidden
        self.visible = visible
    }

    func nextRun() async throws -> String {
        let next: Result<String, Boom> = lock.withLock {
            log.append("run")
            live += 1
            maxLive = max(maxLive, live)
            return runs.isEmpty ? .success("book") : runs.removeFirst()
        }
        defer { lock.withLock { live -= 1 } }
        await Task.yield()
        return try next.get()
    }

    func nextHidden(_ url: URL) -> Bool {
        lock.withLock {
            log.append("hidden \(url.absoluteString)")
            return hidden.isEmpty ? false : hidden.removeFirst()
        }
    }

    func nextVisible(_ url: URL) -> Bool {
        lock.withLock {
            log.append("visible \(url.absoluteString)")
            return visible.isEmpty ? false : visible.removeFirst()
        }
    }

    func step(_ step: NovelDownloadFlow<String>.Step) {
        lock.withLock { steps.append(step) }
    }

    func trace(_ event: String, _ ok: Bool?) {
        lock.withLock { traces.append(ok.map { "\(event):\($0)" } ?? event) }
    }

    func effects(
        hidden customHidden: (@Sendable (URL) async -> Bool)? = nil,
        visible customVisible: (@Sendable (URL) async -> Bool)? = nil
    ) -> NovelDownloadFlow<String>.Effects {
        .init(
            run: { try await self.nextRun() },
            hiddenCheck: customHidden ?? { self.nextHidden($0) },
            visibleCheck: customVisible ?? { self.nextVisible($0) },
            describe: { error in
                let boom = error as? Boom
                return .init(text: boom?.message ?? "", challenge: boom?.challenge, cancelled: boom?.cancelled ?? false)
            },
            onStep: { self.step($0) },
            trace: { self.trace($0, $1) }
        )
    }
}

private func check(_ message: String) -> Result<String, Boom> {
    .failure(Boom(message: message, challenge: checkURL))
}

struct NovelDownloadFlowTests {
    @Test func aDownloadWithoutACheckIsOneRun() async throws {
        let script = Script([.success("book")])
        let flow = NovelDownloadFlow(script.effects())
        guard case let .done(value) = try await flow.run() else { Issue.record("not done"); return }
        #expect(value == "book")
        #expect(script.log == ["run"])
        #expect(flow.runs == 1)
    }

    @Test func aCheckTheHiddenConfirmationPassesRestartsExactlyOnce() async throws {
        let script = Script([check("check"), .success("book")], hidden: [true])
        let flow = NovelDownloadFlow(script.effects())
        guard case .done = try await flow.run() else { Issue.record("not done"); return }
        #expect(script.log == ["run", "hidden \(checkURL.absoluteString)", "run"])
        #expect(script.steps == [.running, .checking, .restarting])
        #expect(script.maxLive == 1)
    }

    @Test func aHiddenFailureOpensTheVisibleWindowAtTheFailedAddressThenRestartsOnce() async throws {
        let script = Script([check("check"), .success("book")], hidden: [false], visible: [true])
        let flow = NovelDownloadFlow(script.effects())
        guard case .done = try await flow.run() else { Issue.record("not done"); return }
        #expect(script.log == [
            "run", "hidden \(checkURL.absoluteString)", "visible \(checkURL.absoluteString)", "run",
        ])
        #expect(script.steps == [.running, .checking, .confirming, .restarting])
        #expect(script.traces == [
            "hidden-check-started", "hidden-check-failed", "visible-check-opened", "visible-check-closed:true",
            "restart",
        ])
    }

    @Test func aChallengedRestartStopsWithAFailureAndNoLoop() async throws {
        let script = Script([check("check"), check("check again"), .success("never")], hidden: [false], visible: [true])
        let flow = NovelDownloadFlow(script.effects())
        guard case let .failed(text, challenge) = try await flow.run() else { Issue.record("not failed"); return }
        #expect(text == "check again")
        #expect(challenge == checkURL)
        #expect(script.log == [
            "run", "hidden \(checkURL.absoluteString)", "visible \(checkURL.absoluteString)", "run",
        ])
    }

    @Test func aHiddenPassWhoseRestartIsChallengedGetsTheVisibleWindowOnceThenStops() async throws {
        let script = Script(
            [check("c1"), check("c2"), check("c3"), .success("never")],
            hidden: [true],
            visible: [true]
        )
        let flow = NovelDownloadFlow(script.effects())
        guard case let .failed(text, challenge) = try await flow.run() else { Issue.record("not failed"); return }
        #expect(text == "c3")
        #expect(challenge == checkURL)
        #expect(flow.runs == 3)
        #expect(script.log.filter { $0.hasPrefix("visible") }.count == 1)
        #expect(script.log.filter { $0.hasPrefix("hidden") }.count == 1)
    }

    @Test func aVisibleWindowClosedWithoutAPassStopsTheAttemptWithTheCheckAsTheFailure() async throws {
        let script = Script([check("check"), .success("never")], hidden: [false], visible: [false])
        let flow = NovelDownloadFlow(script.effects())
        guard case let .failed(text, challenge) = try await flow.run() else { Issue.record("not failed"); return }
        #expect(text == "check")
        #expect(challenge == checkURL)
        #expect(script.log == ["run", "hidden \(checkURL.absoluteString)", "visible \(checkURL.absoluteString)"])
    }

    @Test func aFailureThatIsNoCheckIsTheRowFailureAtOnce() async throws {
        let script = Script([.failure(Boom(message: "example.test answered with HTTP 404."))])
        let flow = NovelDownloadFlow(script.effects())
        guard case let .failed(text, challenge) = try await flow.run() else { Issue.record("not failed"); return }
        #expect(text == "example.test answered with HTTP 404.")
        #expect(challenge == nil)
        #expect(script.log == ["run"])
    }

    @Test func theCoreReportingACancelEndsTheAttempt() async throws {
        let script = Script([.failure(Boom(message: "cancelled", cancelled: true))])
        guard case .cancelled = try await NovelDownloadFlow(script.effects()).run() else {
            Issue.record("not cancelled")
            return
        }
    }

    @Test func cancelWhileTheHiddenConfirmationWaitsLeavesNoRestartAndNoVisibleWindow() async throws {
        let script = Script([check("check"), .success("never")], visible: [true])
        let gate = Gate()
        let flow = NovelDownloadFlow(script.effects(hidden: { url in
            _ = script.nextHidden(url)
            return await gate.wait()
        }))
        let pending = Task { try await flow.run() }
        await gate.waiting()
        flow.cancel()
        await gate.open(true)
        guard case .cancelled = try await pending.value else { Issue.record("not cancelled"); return }
        #expect(script.log == ["run", "hidden \(checkURL.absoluteString)"])
    }

    @Test func cancelDuringTheVisibleWindowIgnoresTheConfirmation() async throws {
        let script = Script([check("check"), .success("never")], hidden: [false])
        let gate = Gate()
        let flow = NovelDownloadFlow(script.effects(visible: { url in
            _ = script.nextVisible(url)
            return await gate.wait()
        }))
        let pending = Task { try await flow.run() }
        await gate.waiting()
        flow.cancel()
        await gate.open(true)
        guard case .cancelled = try await pending.value else { Issue.record("not cancelled"); return }
        #expect(script.log.filter { $0 == "run" }.count == 1)
    }

    @Test func cancelDuringTheRunMeansEvenALateSuccessIsNotDone() async throws {
        let gate = Gate()
        let flow = NovelDownloadFlow<String>(.init(
            run: {
                _ = await gate.wait()
                return "book"
            },
            hiddenCheck: { _ in false },
            visibleCheck: { _ in false },
            describe: { _ in .init(text: "") }
        ))
        let pending = Task { try await flow.run() }
        await gate.waiting()
        flow.cancel()
        await gate.open(true)
        guard case .cancelled = try await pending.value else { Issue.record("not cancelled"); return }
    }

    @Test func oneFlowNeverRunsTwiceAtTheSameTime() async throws {
        let gate = Gate()
        let flow = NovelDownloadFlow<String>(.init(
            run: {
                _ = await gate.wait()
                return "book"
            },
            hiddenCheck: { _ in false },
            visibleCheck: { _ in false },
            describe: { _ in .init(text: "") }
        ))
        let first = Task { try await flow.run() }
        await gate.waiting()
        await #expect(throws: NovelDownloadFlow<String>.AlreadyRunning.self) { try await flow.run() }
        await gate.open(true)
        _ = try await first.value
    }
}

/// Holds a call until the test opens it.
private actor Gate {
    private var continuation: CheckedContinuation<Bool, Never>?
    private var isWaiting = false
    private var watchers: [CheckedContinuation<Void, Never>] = []

    func wait() async -> Bool {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            isWaiting = true
            watchers.forEach { $0.resume() }
            watchers = []
        }
    }

    /// Returns once a call is held.
    func waiting() async {
        if isWaiting {
            return
        }
        await withCheckedContinuation { watchers.append($0) }
    }

    func open(_ value: Bool) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}

struct NovelResolveProgressTests {
    @Test func showsThePluginMessageWithItsCountdownElseThePhase() {
        #expect(NovelResolveProgress(phase: "waiting", message: "Waiting for the download link", remainingSeconds: 12)
            .text == "Waiting for the download link — 12s")
        #expect(NovelResolveProgress(phase: "waiting", remainingSeconds: 3)
            .text == "Waiting for the download link — 3s")
        #expect(NovelResolveProgress(phase: "resolving").text == "Getting the download link")
        #expect(NovelResolveProgress(phase: "waiting", remainingSeconds: 0)
            .text == "Waiting for the download link — 0s")
        #expect(NovelResolveProgress(phase: "").text == "Preparing the download")
        #expect(NovelResolveProgress(phase: "waiting", remainingSeconds: 400)
            .text == "Waiting for the download link — 60s")
    }

    @Test func readsTheRuntimesJSON() {
        let update = NovelResolveProgress.decode(#"{"phase":"waiting","message":"Hold on","remainingSeconds":4}"#)
        #expect(update == NovelResolveProgress(phase: "waiting", message: "Hold on", remainingSeconds: 4))
        #expect(NovelResolveProgress.decode("nonsense") == nil)
    }
}

struct NovelEffectiveSiteTests {
    @Test func aPlaceholderSiteGivesWayToARealAddressOrAUsedHost() {
        let used = ["files.real.net"]
        // A real declared site is kept.
        #expect(NovelEffectiveSite.site(
            declared: "https://novels.real.org",
            known: ["https://other.org/x"],
            usedHosts: used
        )
            == "https://novels.real.org")
        // A placeholder: the first real absolute address (novel, candidate, file), then a used host.
        let declared = "https://example.invalid"
        #expect(NovelEffectiveSite.site(
            declared: declared,
            known: ["/novel/a", "https://books.real.org/book/9?x=1", "https://f.real.net/a"],
            usedHosts: used
        ) == "https://books.real.org")
        #expect(NovelEffectiveSite.site(
            declared: declared,
            known: ["novel/a", "http://files.real.net:8080/a.epub"],
            usedHosts: []
        ) == "http://files.real.net:8080")
        #expect(NovelEffectiveSite.site(declared: declared, known: ["novel/a"], usedHosts: ["x.test", "files.real.net"])
            == "https://files.real.net")
        // Nothing real is known: the declared one stays.
        #expect(NovelEffectiveSite.site(
            declared: declared,
            known: ["https://a.example/x", "ftp://b.org/x"],
            usedHosts: ["c.test"]
        )
            == declared)
    }

    @Test(arguments: ["a.invalid", "novels.example", "x.test", "app.localhost", "localhost", "test"])
    func placeholderHosts(_ host: String) {
        #expect(NovelEffectiveSite.isPlaceholder(host: host))
    }

    @Test func realHostsAreNotPlaceholders() {
        #expect(!NovelEffectiveSite.isPlaceholder(host: "books.real.org"))
        #expect(!NovelEffectiveSite.isPlaceholder(host: "contest.org"))
    }
}

struct NovelCheckPageTests {
    @Test func aCheckPageIsAnyWebPageAt403Or503ButNotAnApiError() {
        func page(_ status: Int, _ type: String, _ body: String, server: String? = nil) -> Bool {
            var headers = ["content-type": type]
            headers["server"] = server
            return NovelBrowserMode.isCheckPage(status: status, headers: headers, body: Data(body.utf8))
        }
        #expect(page(503, "text/html", "<p>wait</p>"))
        #expect(page(403, "text/plain", "<!DOCTYPE html><html>"))
        #expect(page(403, "application/json", "Attention Required"))
        #expect(page(403, "application/json", "{}", server: "cloudflare"))
        #expect(!page(429, "text/html", "<p>slow down</p>"))
        #expect(page(429, "text/html", "<p>captcha</p>"))
        #expect(!page(403, "application/json", #"{"error":"no"}"#))
        #expect(!page(200, "text/html", "<html>just a moment</html>"))
        #expect(NovelBrowserMode.isCheckPage(status: 403, headers: ["CF-Mitigated": "challenge"], body: Data()))
    }
}
