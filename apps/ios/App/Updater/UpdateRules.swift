import Foundation

/// Where releases are published. `OWNER/REPO` (or an empty string) turns the update check off.
enum UpdateConfig {
    static var repo: String {
        Brand.updateRepo
    }

    static let placeholderRepo = "OWNER/REPO"
    /// The automatic check on a return to the foreground runs at most this often; Settings → About →
    /// Check for updates always runs.
    static let throttle: TimeInterval = 6 * 60 * 60
    /// A cold launch checks sooner, so a release published shortly after the last check isn't hidden
    /// for six hours (at most 24 unauthenticated requests a day, far below GitHub's 60 an hour).
    static let launchThrottle: TimeInterval = 60 * 60
    /// "Later" keeps a known update off screen this long.
    static let snooze: TimeInterval = 6 * 60 * 60
    /// The SideStore source files (docs/RELEASING-IOS.md, `scripts/make_sidestore_source.py`).
    static let sourceBase = "https://raw.githubusercontent.com/yorinapp/yorin-ios/main/sidestore/"

    static func isConfigured(_ repo: String) -> Bool {
        !repo.trimmingCharacters(in: .whitespaces).isEmpty && repo != placeholderRepo
    }

    static func releasesURL(repo: String = repo) -> URL? {
        URL(string: "https://api.github.com/repos/\(repo)/releases?per_page=20")
    }
}

/// A file attached to a release.
struct GitHubReleaseAsset: Codable, Equatable, Sendable {
    let name: String
    let browserDownloadURL: URL

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
    }
}

/// A GitHub release, as `GET /repos/{owner}/{repo}/releases` lists it.
struct GitHubRelease: Codable, Equatable, Sendable {
    typealias Asset = GitHubReleaseAsset

    let tagName: String
    let name: String?
    let body: String?
    let draft: Bool
    let prerelease: Bool
    let htmlURL: URL?
    let publishedAt: Date?
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name, body, draft, prerelease, assets
        case htmlURL = "html_url"
        case publishedAt = "published_at"
    }

    static func decodeList(_ data: Data) throws -> [GitHubRelease] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([GitHubRelease].self, from: data)
    }
}

/// An update this build can install: the release and this build's own IPA in it.
struct AppUpdate: Identifiable, Equatable, Codable, Sendable {
    let release: GitHubRelease
    /// This build's asset (`SHIORI_UPDATE_ASSET`), which identifies the variant.
    let asset: GitHubRelease.Asset
    /// The same IPA named `<bundle ID>.ipa`, which SideStore's `install?url=` needs because it takes
    /// the bundle ID from the file name. Nil in releases published without it (before build 53).
    var installAsset: GitHubRelease.Asset?
    /// The notes of every newer release carrying this build's IPA, newest first, so a skipped
    /// release doesn't lose its notes.
    let notes: String

    var id: String {
        release.tagName
    }

    var build: Int {
        UpdateRules.build(fromTag: release.tagName) ?? 0
    }

    /// "0.21.4 (52)" from the tag `v0.21.4-52`.
    var displayVersion: String {
        UpdateRules.marketingVersion(fromTag: release.tagName).map { "\($0) (\(build))" } ?? release.tagName
    }

    static func encode(_ update: AppUpdate) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(update)
    }

    static func decode(_ data: Data) -> AppUpdate? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(AppUpdate.self, from: data)
    }
}

/// The release convention (docs/RELEASING-IOS.md), as the Android app's `ShioriRelease`: tag
/// `v<marketingVersion>-<build>`, e.g. `v0.21.3-51`. Only the build
/// number decides whether a release is newer, and a release is offered only when it carries this
/// build's own IPA.
enum UpdateRules {
    private nonisolated(unsafe) static let tagPattern = /^v(.+?)-(\d+)$/
    /// Yorin Nightly's tags, `nightly-20261209` or `nightly-20261209-2` (docs/nightly.md).
    private nonisolated(unsafe) static let nightlyTagPattern = /^nightly-(\d{2})(\d{2})(\d{2})(\d{2})(?:-(\d+))?$/

    static func tag(marketingVersion: String, build: Int) -> String {
        "v\(marketingVersion)-\(build)"
    }

    /// The build number in `tag`, or nil when the tag doesn't follow the convention.
    static func build(fromTag tag: String) -> Int? {
        // A nightly tag is a date and the build of the day; its build number is `yyMMddNN`, which is what
        // YORIN_NIGHTLY_BUILD must be (`nightly-20261209` is 26120901, `-2` is 26120902).
        if let nightly = tag.trimmingCharacters(in: .whitespaces).wholeMatch(of: nightlyTagPattern) {
            let (year, month, day) = (Int(nightly.output.2), Int(nightly.output.3), Int(nightly.output.4))
            guard let year, let month, let day else { return nil }
            let sequence = nightly.output.5.flatMap { Int($0) } ?? 1
            return year * 1_000_000 + month * 10000 + day * 100 + sequence
        }
        guard let match = tag.trimmingCharacters(in: .whitespaces).wholeMatch(of: tagPattern) else { return nil }
        return Int(match.output.2)
    }

    static func marketingVersion(fromTag tag: String) -> String? {
        tag.trimmingCharacters(in: .whitespaces).wholeMatch(of: tagPattern).map { String($0.output.1) }
    }

    static func isNewer(tag: String, installedBuild: Int) -> Bool {
        guard let build = build(fromTag: tag) else { return false }
        return build > installedBuild
    }

    /// Published (not draft, not pre-release), newer, and carrying `assetName`, newest first.
    static func candidates(
        _ releases: [GitHubRelease],
        assetName: String,
        installedBuild: Int
    ) -> [(GitHubRelease, GitHubRelease.Asset)] {
        releases
            .filter { !$0.draft && !$0.prerelease && isNewer(tag: $0.tagName, installedBuild: installedBuild) }
            .compactMap { release in
                release.assets.first { $0.name == assetName }.map { (release, $0) }
            }
            .sorted { (build(fromTag: $0.0.tagName) ?? 0) > (build(fromTag: $1.0.tagName) ?? 0) }
    }

    /// The newest qualifying release, unless its tag was skipped: skipping hides only that tag, and
    /// the next tag is offered again. `bundleID` finds the `<bundle ID>.ipa` copy SideStore installs,
    /// in the same release only (a release holds one build per bundle ID).
    static func pick(
        _ releases: [GitHubRelease],
        assetName: String,
        installedBuild: Int,
        bundleID: String? = nil,
        skipped: Set<String> = []
    ) -> AppUpdate? {
        let newer = candidates(releases, assetName: assetName, installedBuild: installedBuild)
        guard let (release, asset) = newer.first, !skipped.contains(release.tagName) else { return nil }
        let installName = bundleID.map(UpdateVariant.installAssetName(bundleID:))
        return AppUpdate(
            release: release,
            asset: asset,
            installAsset: release.assets.first { $0.name == installName },
            notes: combinedNotes(newer.map(\.0))
        )
    }

    static func combinedNotes(_ newestFirst: [GitHubRelease]) -> String {
        if newestFirst.count <= 1 {
            return newestFirst.first?.body ?? ""
        }
        return newestFirst.map { "### \($0.tagName)\n\($0.body ?? "")" }.joined(separator: "\n\n")
    }

    /// Whether an automatic check is due: always when forced, never when switched off, otherwise
    /// at most once per `throttle`.
    static func shouldCheck(
        now: Date,
        lastCheck: Date?,
        force: Bool,
        automaticEnabled: Bool,
        throttle: TimeInterval = UpdateConfig.throttle
    ) -> Bool {
        if force {
            return true
        }
        guard automaticEnabled else { return false }
        guard let lastCheck else { return true }
        // A clock set back counts as due rather than blocking checks until it catches up.
        return now.timeIntervalSince(lastCheck) >= throttle || now < lastCheck
    }

    /// Whether a known update may show without being asked for: still newer than this build, not
    /// skipped, and not put off with "Later" (a snooze left by a clock set back doesn't count).
    static func shouldPresent(
        _ update: AppUpdate,
        installedBuild: Int,
        skipped: Set<String>,
        snoozedUntil: Date?,
        now: Date,
        snooze: TimeInterval = UpdateConfig.snooze
    ) -> Bool {
        guard update.build > installedBuild, !skipped.contains(update.release.tagName) else { return false }
        guard let snoozedUntil else { return true }
        return now >= snoozedUntil || snoozedUntil.timeIntervalSince(now) > snooze
    }
}

/// Which IPA this build installs from a release.
enum UpdateVariant {
    static let infoKey = "ShioriUpdateAsset"
    static let friendsBundleID = "app.yorin.ios.friends"

    /// The `ShioriUpdateAsset` Info.plist key (the `SHIORI_UPDATE_ASSET` build setting); when it's
    /// missing or unexpanded, `Yorin-Friends.ipa` for the Friends bundle ID and `Yorin.ipa` otherwise.
    static func assetName(infoValue: String?, bundleID: String?) -> String {
        if let value = infoValue?.trimmingCharacters(in: .whitespaces), !value.isEmpty, !value.hasPrefix("$(") {
            return value
        }
        return bundleID == friendsBundleID ? "Yorin-Friends.ipa" : "Yorin.ipa"
    }

    static func assetName(bundle: Bundle = .main) -> String {
        assetName(
            infoValue: bundle.object(forInfoDictionaryKey: infoKey) as? String,
            bundleID: bundle.bundleIdentifier
        )
    }

    /// The copy of the IPA that SideStore installs from a URL. SideStore uses the file name as the
    /// bundle ID and refuses the app when they differ.
    static func installAssetName(bundleID: String) -> String {
        "\(bundleID).ipa"
    }

    /// This variant's SideStore source: `Yorin-Friends.ipa` → `…/sidestore/yorin-friends.json`.
    /// A build whose source file isn't named after its asset (Yorin Nightly, which the Yorin source lists) passes
    /// `source` (`Brand.sidestoreSource`).
    static func sourceURL(
        assetName: String,
        source: String? = Brand.sidestoreSource,
        base: String = UpdateConfig.sourceBase
    ) -> URL? {
        let slug = source ?? assetName.lowercased().replacingOccurrences(of: ".ipa", with: "")
        return URL(string: "\(base)\(slug).json")
    }
}

/// The URLs "Install with SideStore" tries, in order: SideStore, AltStore, then the release page.
enum SideStoreLink {
    /// Everything but unreserved characters is escaped, so the download URL's own `?`, `&` and `=`
    /// stay inside the `url` parameter.
    private static let allowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    static func installURL(scheme: String, download: URL) -> URL? {
        link(scheme: scheme, action: "install", url: download)
    }

    static func candidates(download: URL, releasePage: URL?) -> [URL] {
        [installURL(scheme: "sidestore", download: download), installURL(scheme: "altstore", download: download)]
            .compactMap(\.self) + [releasePage ?? download]
    }

    /// SideStore and AltStore get the `<bundle ID>.ipa` copy. Without it (an older release) only the
    /// release page is offered, because SideStore refuses any other file name.
    static func candidates(for update: AppUpdate) -> [URL] {
        guard let install = update.installAsset else {
            return [update.release.htmlURL ?? update.asset.browserDownloadURL]
        }
        return candidates(download: install.browserDownloadURL, releasePage: update.release.htmlURL)
    }

    /// `sidestore://source?url=…`, then AltStore's, then the source file itself: adding the variant's
    /// source lets SideStore list Yorin and update it on its own.
    static func sourceCandidates(source: URL) -> [URL] {
        [
            link(scheme: "sidestore", action: "source", url: source),
            link(scheme: "altstore", action: "source", url: source),
        ]
        .compactMap(\.self) + [source]
    }

    private static func link(scheme: String, action: String, url: URL) -> URL? {
        guard let encoded = url.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed) else {
            return nil
        }
        return URL(string: "\(scheme)://\(action)?url=\(encoded)")
    }
}

extension Bundle {
    /// CFBundleVersion as a number (the build number releases are compared on).
    var buildNumber: Int {
        (object(forInfoDictionaryKey: "CFBundleVersion") as? String).flatMap(Int.init) ?? 0
    }

    /// "0.21.3 (51)".
    var versionWithBuild: String {
        "\(shortVersion) (\(object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"))"
    }
}
