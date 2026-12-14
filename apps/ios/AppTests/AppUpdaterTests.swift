import Foundation
import Testing
@testable import Tachiyomi

struct UpdateRulesTests {
    private static let plain = "Yorin.ipa"
    private static let friends = "Yorin-Friends.ipa"
    private static let plainID = "app.yorin.ios"
    private static let friendsID = "app.yorin.ios.friends"

    private func release(
        _ tag: String,
        _ assets: String...,
        draft: Bool = false,
        prerelease: Bool = false,
        body: String = ""
    ) -> GitHubRelease {
        GitHubRelease(
            tagName: tag,
            name: nil,
            body: body,
            draft: draft,
            prerelease: prerelease,
            htmlURL: URL(string: "https://github.com/yorinapp/yorin-ios/releases/tag/\(tag)"),
            publishedAt: nil,
            assets: assets.map {
                .init(name: $0, browserDownloadURL: URL(string: "https://example.com/\(tag)/\($0)")!)
            }
        )
    }

    @Test func parsesTheBuildFromTheTag() {
        #expect(UpdateRules.build(fromTag: "v0.21.3-51") == 51)
        #expect(UpdateRules.build(fromTag: "v1.0.0-beta-112") == 112)
        #expect(UpdateRules.build(fromTag: "v0.21.3-52-plain") == nil)
        #expect(UpdateRules.build(fromTag: "v0.21.3") == nil)
        #expect(UpdateRules.build(fromTag: "0.21.3-51") == nil)
        #expect(UpdateRules.marketingVersion(fromTag: "v0.21.3-51") == "0.21.3")
        #expect(UpdateRules.tag(marketingVersion: "0.21.3", build: 51) == "v0.21.3-51")
    }

    @Test func readsNightlyTagsAsYyMMddNN() {
        #expect(UpdateRules.build(fromTag: "nightly-20261209") == 26_120_901)
        #expect(UpdateRules.build(fromTag: "nightly-20261209-2") == 26_120_902)
        #expect(UpdateRules.build(fromTag: "nightly-2026") == nil)
        #expect(UpdateRules.isNewer(tag: "nightly-20261210", installedBuild: 26_120_902))
    }

    @Test func offersOnlyAHigherBuild() {
        #expect(UpdateRules.isNewer(tag: "v0.21.3-52", installedBuild: 51))
        #expect(!UpdateRules.isNewer(tag: "v0.21.3-51", installedBuild: 51))
        #expect(!UpdateRules.isNewer(tag: "v0.22.0-50", installedBuild: 51))
        #expect(!UpdateRules.isNewer(tag: "v0.22.0", installedBuild: 51))
    }

    @Test func ignoresDraftsAndPrereleases() {
        let releases = [
            release("v0.21.3-54", Self.plain, draft: true),
            release("v0.21.3-53", Self.plain, prerelease: true),
            release("v0.21.3-52", Self.plain),
        ]
        #expect(UpdateRules.pick(releases, assetName: Self.plain, installedBuild: 51)?.release.tagName == "v0.21.3-52")
    }

    @Test func picksTheNewestReleaseCarryingThisBuildsAsset() {
        let releases = [
            release("v0.21.3-52", Self.friends, "Shiori-Friends.ipa"),
            release("v0.21.3-54", Self.plain),
            release("v0.21.3-53", Self.friends, Self.plain),
            release("v0.21.3-50", Self.friends, Self.plain),
        ]
        let friends = UpdateRules.pick(releases, assetName: Self.friends, installedBuild: 51)
        #expect(friends?.release.tagName == "v0.21.3-53")
        #expect(friends?.asset.name == Self.friends)
        #expect(UpdateRules.pick(releases, assetName: Self.plain, installedBuild: 51)?.release.tagName == "v0.21.3-54")
        #expect(UpdateRules.pick(releases, assetName: "Shiori.ipa", installedBuild: 51) == nil)
        #expect(UpdateRules.pick(releases, assetName: Self.friends, installedBuild: 53) == nil)
    }

    @Test func skippingHidesOnlyThatTag() {
        var releases = [release("v0.21.3-52", Self.plain)]
        #expect(UpdateRules.pick(releases, assetName: Self.plain, installedBuild: 51, skipped: ["v0.21.3-52"]) == nil)
        releases.append(release("v0.21.3-53", Self.plain))
        let next = UpdateRules.pick(releases, assetName: Self.plain, installedBuild: 51, skipped: ["v0.21.3-52"])
        #expect(next?.release.tagName == "v0.21.3-53")
    }

    @Test func combinesTheNotesOfEveryNewerRelease() {
        let releases = [
            release("v0.21.3-52", Self.plain, body: "fifty-two"),
            release("v0.21.3-53", Self.plain, body: "fifty-three"),
            release("v0.21.3-50", Self.plain, body: "old"),
        ]
        #expect(
            UpdateRules.pick(releases, assetName: Self.plain, installedBuild: 51)?.notes
                == "### v0.21.3-53\nfifty-three\n\n### v0.21.3-52\nfifty-two"
        )
        #expect(UpdateRules.pick(releases, assetName: Self.plain, installedBuild: 52)?.notes == "fifty-three")
        #expect(
            UpdateRules.pick(releases, assetName: Self.plain, installedBuild: 52)?.displayVersion == "0.21.3 (53)"
        )
    }

    @Test func decodesTheGitHubReleaseList() throws {
        let json = """
        [{"tag_name":"v0.21.3-52","name":"Shiori","body":"**New**","draft":false,"prerelease":false,
          "html_url":"https://github.com/yorinapp/yorin-ios/releases/tag/v0.21.3-52",
          "published_at":"2026-11-29T10:00:00Z",
          "assets":[{"name":"Yorin.ipa","browser_download_url":"https://example.com/Yorin.ipa"}]}]
        """
        let releases = try GitHubRelease.decodeList(Data(json.utf8))
        #expect(releases.first?.assets.first?.name == "Yorin.ipa")
        #expect(releases.first?.publishedAt != nil)
    }

    @Test func repoPlaceholderTurnsTheCheckOff() {
        #expect(!UpdateConfig.isConfigured("OWNER/REPO"))
        #expect(!UpdateConfig.isConfigured(""))
        #expect(UpdateConfig.isConfigured("yorinapp/yorin-ios"))
        #expect(
            UpdateConfig.releasesURL()?.absoluteString
                == "https://api.github.com/repos/yorinapp/yorin-ios/releases?per_page=20"
        )
    }

    @Test func mapsTheVariantToItsAsset() {
        #expect(UpdateVariant.assetName(infoValue: Self.friends, bundleID: Self.friendsID) == Self.friends)
        #expect(UpdateVariant.assetName(infoValue: nil, bundleID: Self.friendsID) == Self.friends)
        #expect(UpdateVariant.assetName(infoValue: "", bundleID: Self.plainID) == Self.plain)
        #expect(UpdateVariant.assetName(infoValue: "$(SHIORI_UPDATE_ASSET)", bundleID: Self.plainID) == Self.plain)
        // The test host is the YorinFriends target: SHIORI_UPDATE_ASSET = Yorin-Friends.ipa.
        #expect(UpdateVariant.assetName() == Self.friends)
    }

    @Test func buildsAndEncodesTheSideStoreURL() throws {
        let download = try #require(URL(string: "https://example.com/dl/Shiori.ipa?token=a b&x=1"
                .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""))
        let url = try #require(SideStoreLink.installURL(scheme: "sidestore", download: download))
        #expect(url.absoluteString.hasPrefix("sidestore://install?url=https%3A%2F%2Fexample.com%2Fdl%2FShiori.ipa%3F"))
        #expect(!url.absoluteString.dropFirst("sidestore://install?url=".count).contains("&"))
        let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "url" }?.value
        #expect(value == download.absoluteString)
    }

    @Test func installFallsBackToAltStoreThenTheReleasePage() throws {
        let download = try #require(URL(string: "https://example.com/Shiori.ipa"))
        let page = try #require(URL(string: "https://github.com/yorinapp/yorin-ios/releases/tag/v0.21.3-52"))
        let urls = SideStoreLink.candidates(download: download, releasePage: page)
        #expect(urls.map { $0.scheme ?? "" } == ["sidestore", "altstore", "https"])
        #expect(urls.last == page)
        #expect(SideStoreLink.candidates(download: download, releasePage: nil).last == download)
    }

    @Test func findsTheBundleIDCopyInTheSameReleaseOnly() {
        let releases = [
            release("v0.21.3-54", Self.plain, "app.yorin.ios.ipa", Self.friends, "app.yorin.ios.friends.ipa"),
            release("v0.21.3-53", Self.plain, Self.friends, "app.yorin.ios.ipa"),
        ]
        let plain = UpdateRules.pick(releases, assetName: Self.plain, installedBuild: 52, bundleID: Self.plainID)
        #expect(plain?.release.tagName == "v0.21.3-54")
        #expect(plain?.installAsset?.browserDownloadURL.absoluteString
            == "https://example.com/v0.21.3-54/app.yorin.ios.ipa")
        let friends = UpdateRules.pick(releases, assetName: Self.friends, installedBuild: 52, bundleID: Self.friendsID)
        #expect(friends?.installAsset?.browserDownloadURL.absoluteString
            == "https://example.com/v0.21.3-54/app.yorin.ios.friends.ipa")
        // Release 53 has no app.yorin.ios.friends.ipa: nothing SideStore would accept.
        let older = UpdateRules.pick(
            [releases[1]], assetName: Self.friends, installedBuild: 52, bundleID: Self.friendsID
        )
        #expect(older != nil)
        #expect(older?.installAsset == nil)
        #expect(UpdateVariant.installAssetName(bundleID: Self.friendsID) == "app.yorin.ios.friends.ipa")
    }

    @Test func installsTheBundleIDCopyOrOpensTheReleasePage() throws {
        let releases = [release("v0.21.3-53", Self.friends, "app.yorin.ios.friends.ipa")]
        let update = try #require(UpdateRules.pick(
            releases, assetName: Self.friends, installedBuild: 52, bundleID: Self.friendsID
        ))
        let urls = SideStoreLink.candidates(for: update)
        #expect(urls.map { $0.scheme ?? "" } == ["sidestore", "altstore", "https"])
        let value = URLComponents(url: urls[0], resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "url" }?.value
        // SideStore takes the bundle ID from this file name (AppManager.resolveApp).
        #expect(value.flatMap(URL.init(string:))?.deletingPathExtension().lastPathComponent == Self.friendsID)
        #expect(urls.last == update.release.htmlURL)

        let old = try #require(UpdateRules.pick(
            [release("v0.21.3-52", Self.friends)],
            assetName: Self.friends,
            installedBuild: 51,
            bundleID: Self.friendsID
        ))
        #expect(SideStoreLink.candidates(for: old) == [old.release.htmlURL].compactMap(\.self))
    }

    @Test func mapsTheVariantToItsSideStoreSource() throws {
        let base = "https://raw.githubusercontent.com/yorinapp/yorin-ios/main/sidestore/"
        #expect(UpdateVariant.sourceURL(assetName: Self.friends)?.absoluteString == base + "yorin-friends.json")
        #expect(UpdateVariant.sourceURL(assetName: Self.plain)?.absoluteString == base + "yorin.json")
        let source = try #require(UpdateVariant.sourceURL(assetName: Self.plain))
        let urls = SideStoreLink.sourceCandidates(source: source)
        #expect(urls.map(\.absoluteString) == [
            "sidestore://source?url=https%3A%2F%2Fraw.githubusercontent.com%2Fyorinapp%2Fyorin-ios%2Fmain%2Fsidestore%2Fyorin.json",
            "altstore://source?url=https%3A%2F%2Fraw.githubusercontent.com%2Fyorinapp%2Fyorin-ios%2Fmain%2Fsidestore%2Fyorin.json",
            source.absoluteString,
        ])
    }

    @Test func presentsAKnownUpdateUnlessSkippedSnoozedOrInstalled() throws {
        let update = try #require(UpdateRules.pick(
            [release("v0.21.3-52", Self.plain)],
            assetName: Self.plain,
            installedBuild: 51
        ))
        let now = Date(timeIntervalSince1970: 1_000_000)
        let hour: TimeInterval = 3600
        func present(build: Int = 51, skipped: Set<String> = [], until: Date? = nil) -> Bool {
            UpdateRules.shouldPresent(update, installedBuild: build, skipped: skipped, snoozedUntil: until, now: now)
        }
        #expect(present())
        #expect(!present(build: 52))
        #expect(!present(skipped: ["v0.21.3-52"]))
        #expect(!present(until: now + hour))
        #expect(present(until: now - hour))
        // A snooze further out than a snooze lasts was left by a clock set back.
        #expect(present(until: now + 30 * hour))
    }

    @Test func throttlesAutomaticChecks() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let hour: TimeInterval = 3600
        #expect(UpdateRules.shouldCheck(now: now, lastCheck: nil, force: false, automaticEnabled: true))
        #expect(!UpdateRules.shouldCheck(now: now, lastCheck: now - 5 * hour, force: false, automaticEnabled: true))
        #expect(UpdateRules.shouldCheck(now: now, lastCheck: now - 6 * hour, force: false, automaticEnabled: true))
        #expect(!UpdateRules.shouldCheck(now: now, lastCheck: nil, force: false, automaticEnabled: false))
        #expect(UpdateRules.shouldCheck(now: now, lastCheck: now - hour, force: true, automaticEnabled: false))
        #expect(UpdateRules.shouldCheck(now: now, lastCheck: now + hour, force: false, automaticEnabled: true))
    }
}

@MainActor
struct AppUpdaterTests {
    private func make(
        status: Int = 200,
        json: String = "[]",
        installedBuild: Int = 51,
        now: Date = Date(timeIntervalSince1970: 1_000_000),
        defaults existing: UserDefaults? = nil
    ) throws -> (AppUpdater, UserDefaults) {
        let defaults = try existing ?? #require(UserDefaults(suiteName: "AppUpdaterTests-\(UUID().uuidString)"))
        let updater = AppUpdater(
            defaults: defaults,
            assetName: "Yorin.ipa",
            bundleID: "app.yorin.ios",
            installedBuild: installedBuild,
            now: { now },
            fetch: { request in
                let response = HTTPURLResponse(
                    url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil
                )!
                return (Data(json.utf8), response)
            }
        )
        return (updater, defaults)
    }

    private let oneRelease = """
    [{"tag_name":"v0.21.3-52","body":"New","draft":false,"prerelease":false,
      "assets":[{"name":"Yorin.ipa","browser_download_url":"https://example.com/Yorin.ipa"}]}]
    """

    @Test func automaticCheckIsThrottled() async throws {
        let (updater, defaults) = try make(json: oneRelease)
        defaults.set(Date(timeIntervalSince1970: 1_000_000 - 3600), forKey: AppUpdater.lastCheckKey)
        #expect(await updater.check() == nil)
        #expect(updater.status == .idle)
        #expect(await updater.check(force: true)?.release.tagName == "v0.21.3-52")
        #expect(updater.presented?.release.tagName == "v0.21.3-52")
    }

    @Test func automaticCheckLeavesTheUpdatePendingAndRespectsSkips() async throws {
        let (updater, _) = try make(json: oneRelease)
        let update = try #require(await updater.check())
        #expect(updater.pending == update)
        #expect(updater.presented == nil)
        updater.skip(update)
        #expect(updater.skippedTags == ["v0.21.3-52"])
        #expect(updater.pending == nil)
        let (again, defaults) = try make(json: oneRelease)
        defaults.set(["v0.21.3-52"], forKey: AppUpdater.skippedKey)
        #expect(await again.check() == nil)
        #expect(again.status == .upToDate)
    }

    @Test func rateLimitIsSilentUnlessForced() async throws {
        let (updater, _) = try make(status: 403)
        #expect(await updater.check() == nil)
        #expect(updater.status == .idle)
        _ = await updater.check(force: true)
        guard case .failed = updater.status else {
            Issue.record("expected a failure, got \(updater.status)")
            return
        }
    }

    @Test func aKnownUpdateSurvivesARelaunchUntilInstalled() async throws {
        let (updater, defaults) = try make(json: oneRelease)
        let update = try #require(await updater.check())
        #expect(updater.presentable == update)
        // The next launch is within the throttle: no check, but the update is still known.
        let (relaunched, _) = try make(json: "[]", defaults: defaults)
        #expect(await relaunched.check() == nil)
        #expect(relaunched.pending == update)
        #expect(relaunched.presentable == update)
        #expect(relaunched.status == .available(update))
        // Once build 52 is installed it's forgotten.
        let (updated, _) = try make(installedBuild: 52, defaults: defaults)
        #expect(updated.pending == nil)
        #expect(defaults.data(forKey: AppUpdater.pendingKey) == nil)
    }

    @Test func laterSnoozesTheKnownUpdate() async throws {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let (updater, defaults) = try make(json: oneRelease, now: now)
        let update = try #require(await updater.check())
        updater.presented = update
        updater.dismiss()
        updater.snooze()
        #expect(updater.presentable == nil)
        #expect(updater.pending == update)
        let (later, _) = try make(now: now + UpdateConfig.snooze, defaults: defaults)
        #expect(later.presentable == update)
    }

    @Test func launchCheckUsesTheShorterThrottle() async throws {
        let (updater, defaults) = try make(json: oneRelease)
        defaults.set(Date(timeIntervalSince1970: 1_000_000 - 2 * 3600), forKey: AppUpdater.lastCheckKey)
        #expect(await updater.check() == nil)
        #expect(await updater.check(throttle: UpdateConfig.launchThrottle)?.release.tagName == "v0.21.3-52")
    }

    @Test func anUpToDateCheckForgetsTheKnownUpdate() async throws {
        let (updater, defaults) = try make(json: oneRelease)
        _ = await updater.check()
        defaults.removeObject(forKey: AppUpdater.lastCheckKey)
        let (later, _) = try make(json: "[]", installedBuild: 51, defaults: defaults)
        #expect(await later.check() == nil)
        #expect(later.pending == nil)
        #expect(later.status == .upToDate)
    }

    @Test func switchedOffAutomaticCheckDoesNothing() async throws {
        let (updater, _) = try make(json: oneRelease)
        updater.automaticEnabled = false
        #expect(await updater.check() == nil)
        #expect(updater.status == .idle)
    }
}
