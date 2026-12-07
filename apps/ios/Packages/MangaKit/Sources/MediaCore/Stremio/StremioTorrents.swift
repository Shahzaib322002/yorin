import Foundation

/// A torrent stream an add-on returned (`infoHash`, or a `magnet:` url), playable only through torrent streaming
/// when the viewer picks it (apps/ios/README.md, "Torrent streaming"). Never part of `StremioStreamResult.streams`, so
/// autoplay, failover and downloads never use one; the stream picker lists it after every web/debrid stream.
public struct StremioTorrent: Sendable, Hashable, Identifiable {
    /// 40 lower-case hex characters.
    public var infoHash: String
    /// The add-on's file index in the torrent (`fileIdx`).
    public var fileIdx: Int?
    /// Peer sources for the engine: the add-on's `sources`, then a magnet's `tr=` trackers as `tracker:<url>`.
    public var sources: [String]
    /// `behaviorHints.filename`: picks the file in a season pack and the player's container.
    public var filename: String?
    public var videoSize: Int64?
    public var quality: String?
    public var addonName: String
    /// The add-on's own line, whitespace folded.
    public var detail: String?
    /// Seeders, when the add-on's text says ("👤 42", "Seeders: 42").
    public var seeders: Int?
    public var bingeGroup: String?
    /// A display name for the magnet (`dn`): the magnet's own, else the add-on's title line.
    public var name: String?

    public init(
        infoHash: String,
        fileIdx: Int? = nil,
        sources: [String] = [],
        filename: String? = nil,
        videoSize: Int64? = nil,
        quality: String? = nil,
        addonName: String,
        detail: String? = nil,
        seeders: Int? = nil,
        bingeGroup: String? = nil,
        name: String? = nil
    ) {
        self.infoHash = infoHash
        self.fileIdx = fileIdx
        self.sources = sources
        self.filename = filename
        self.videoSize = videoSize
        self.quality = quality
        self.addonName = addonName
        self.detail = detail
        self.seeders = seeders
        self.bingeGroup = bingeGroup
        self.name = name
    }

    /// One torrent file: the same hash with another file index is another stream.
    public var id: String {
        key
    }

    public var key: String {
        "\(infoHash):\(fileIdx.map(String.init) ?? "-")"
    }

    /// MP4 by the file name; everything else plays as MKV (mpv), which is what most torrents carry.
    public var container: StreamContainer {
        guard let filename else { return .mkv }
        let sniffed = StremioStreams.container(url: "https://file/", filename: filename)
        return sniffed == .unknown ? .mkv : sniffed
    }

    /// The picker's subtitle: "Release · 1.4 GB · 👤 42 · MKV".
    public var detailLine: String {
        var parts: [String] = []
        if let detail {
            parts.append(detail)
        }
        if let videoSize, videoSize > 0, detail?.contains("GB") != true, detail?.contains("MB") != true {
            parts.append(ByteCountFormatter.string(fromByteCount: videoSize, countStyle: .file))
        }
        if let seeders, detail?.contains("👤") != true, detail?.lowercased().contains("seed") != true {
            parts.append("\(seeders) seeders")
        }
        parts.append(container.rawValue.uppercased())
        return parts.joined(separator: " · ")
    }
}

/// Info hashes and magnet links (the desktop's `yorin_torrent::magnet`, for what the app shows and validates; the
/// engine builds the real magnet with public trackers).
public enum TorrentMagnet {
    /// 40 hex characters (any case, `urn:btih:` allowed) or 32 base32 characters → lower-case hex; else nil.
    public static func normalizeInfoHash(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("urn:btih:") {
            text = String(text.dropFirst("urn:btih:".count))
        }
        if text.count == 40, text.allSatisfy(\.isHexDigit) {
            return text.lowercased()
        }
        if text.count == 32, let bytes = base32(text) {
            return bytes.map { String(format: "%02x", $0) }.joined()
        }
        return nil
    }

    /// The info hash of a `magnet:` URL (`xt=urn:btih:…`).
    public static func infoHash(ofMagnet url: String) -> String? {
        pairs(url).first { $0.key.lowercased() == "xt" }.flatMap { normalizeInfoHash($0.value) }
    }

    /// The `tr=` trackers of a `magnet:` URL, decoded.
    public static func trackers(ofMagnet url: String) -> [String] {
        pairs(url).filter { $0.key.lowercased() == "tr" }.map(\.value).filter { !$0.isEmpty }
    }

    /// The `dn=` display name of a `magnet:` URL.
    public static func displayName(ofMagnet url: String) -> String? {
        pairs(url).first { $0.key.lowercased() == "dn" }?.value
    }

    private static func pairs(_ url: String) -> [(key: String, value: String)] {
        guard url.lowercased().hasPrefix("magnet:?") else { return [] }
        return url.dropFirst("magnet:?".count).split(separator: "&").compactMap { pair in
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { return nil }
            let value = String(parts[1]).replacingOccurrences(of: "+", with: " ")
            return (String(parts[0]), value.removingPercentEncoding ?? value)
        }
    }

    private static func base32(_ text: String) -> [UInt8]? {
        var bits: UInt64 = 0
        var count = 0
        var out: [UInt8] = []
        for char in text.uppercased() {
            guard let ascii = char.asciiValue else { return nil }
            let value: UInt64
            switch ascii {
            case 65 ... 90: value = UInt64(ascii - 65)
            case 50 ... 55: value = UInt64(ascii - 50 + 26)
            default: return nil
            }
            bits = (bits << 5) | value
            count += 5
            if count >= 8 {
                count -= 8
                out.append(UInt8((bits >> UInt64(count)) & 0xFF))
                bits &= (1 << UInt64(count)) - 1
            }
        }
        return out.count == 20 ? out : nil
    }

    /// Seeders from an add-on's text: Seeder's "👤 42", or "Seeders: 42" / "S: 42".
    public static func seeders(_ text: String) -> Int? {
        let patterns = [#"👤\s*(\d+)"#, #"(?i)\bseed(?:er)?s?\s*[:=]?\s*(\d+)"#]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text) else { continue }
            return Int(text[range])
        }
        return nil
    }
}

/// Whether torrent streams may be offered and started now.
public enum TorrentAvailability: Sendable, Hashable {
    /// Torrent streaming is off (the default).
    case off
    /// On, but "Only with a VPN" is on and no VPN is connected.
    case needsVPN
    case allowed

    /// The gate, the same as the desktop's `torrent::gate`.
    public static func gate(enabled: Bool, requireVPN: Bool, vpnActive: Bool) -> TorrentAvailability {
        if !enabled {
            return .off
        }
        if requireVPN, !vpnActive {
            return .needsVPN
        }
        return .allowed
    }
}

/// What the stream picker shows for a result: torrent rows (only when allowed), TorBox choices, and the quiet
/// hidden line. TorBox and Real-Debrid rows cover cached and uncached torrent hashes; only an explicit tap adds an
/// uncached hash to that service.
public struct TorrentPickerState: Sendable, Hashable {
    public var torrents: [StremioTorrent]
    /// All torrent offers when TorBox is connected. `torBoxCached` marks the ones that can play immediately.
    public var torbox: [StremioTorrent]
    public var torBoxCached: Set<String>
    /// All torrents get a Real-Debrid choice when connected; `realDebridCached` identifies account-ready ones.
    public var realDebrid: [StremioTorrent]
    public var realDebridCached: Set<String>
    public var hiddenLine: String?

    public init(
        _ result: StremioStreamResult,
        availability: TorrentAvailability,
        torBoxCached: Set<String> = [],
        torBoxEnabled: Bool = false,
        realDebridCached: Set<String> = [],
        realDebridEnabled: Bool = false
    ) {
        let rdCached = realDebridEnabled ? realDebridCached : []
        self.torBoxCached = torBoxCached
        self.realDebridCached = rdCached
        torbox = torBoxEnabled
            ? result.torrents.filter { torBoxCached.contains($0.infoHash) || !rdCached.contains($0.infoHash) }
            : []
        realDebrid = realDebridEnabled
            ? result.torrents.filter { !torBoxCached.contains($0.infoHash) }
            : []
        let rest = result.torrents.filter {
            !torBoxCached.contains($0.infoHash) && !rdCached.contains($0.infoHash)
        }
        let cachedTorBoxCount = result.torrents.filter { torBoxCached.contains($0.infoHash) }.count
        let torBoxUncachedCount = torBoxEnabled && !realDebridEnabled
            ? torbox.filter { !torBoxCached.contains($0.infoHash) }.count
            : 0
        let hidden = result.hiddenTorrents - cachedTorBoxCount - realDebrid.count - torBoxUncachedCount
        switch availability {
        case .allowed:
            torrents = rest
            // Without TorBox, uncached torrents are visible as P2P; with TorBox they also have an add-to-TorBox row.
            hiddenLine = StremioStreams.hiddenTorrentsText(
                hidden - (torBoxEnabled || realDebridEnabled ? 0 : rest.count)
            )
        case .off:
            torrents = []
            hiddenLine = StremioStreams.hiddenTorrentsText(hidden)
        case .needsVPN:
            torrents = []
            hiddenLine = StremioStreams.hiddenTorrentsText(hidden).map { line in
                rest.isEmpty || torBoxEnabled ? line : "\(line): connect a VPN to play them"
            }
        }
    }
}

/// "Only with a VPN" on iOS: interfaces in the system proxy settings' `__SCOPED__` dictionary
/// (`CFNetworkCopySystemProxySettings`). A connected VPN (WireGuard, OpenVPN, IKEv2, L2TP, the VPN apps) adds its
/// tunnel there (`utun4`, `ipsec0`, `ppp0`, `tun0`, `tap0`); without one it lists only Wi-Fi and cellular (`en0`,
/// `pdp_ip0`). Unlike `getifaddrs` it doesn't see the system's own idle `utun` interfaces.
///
/// Best effort: it can't know whether a split-tunnel VPN routes BitTorrent, and a proxy-only "VPN" doesn't count.
public enum VPNDetector {
    public static let prefixes = ["utun", "ipsec", "ppp", "tun", "tap"]

    public struct Check: Sendable, Hashable {
        public var active: Bool
        /// The interface that looked like a VPN ("utun4"), for the settings line.
        public var interface: String?

        public init(active: Bool, interface: String?) {
            self.active = active
            self.interface = interface
        }
    }

    /// The check over the system proxy settings dictionary.
    public static func check(proxySettings: [String: Any]?) -> Check {
        let scoped = proxySettings?["__SCOPED__"] as? [String: Any] ?? [:]
        return check(interfaces: Array(scoped.keys))
    }

    /// The check over interface names.
    public static func check(interfaces: [String]) -> Check {
        let found = interfaces.sorted().first { name in
            let lower = name.lowercased()
            return prefixes.contains { lower.hasPrefix($0) }
        }
        return Check(active: found != nil, interface: found)
    }
}

/// One row of an add-on's stream list.
public enum StremioPick: Sendable, Hashable {
    case web(StremioPlayable)
    /// A cached or explicitly addable TorBox choice ("TB ⚡" / "TB +").
    case torbox(StremioTorrent)
    /// A cached or explicitly addable Real-Debrid choice ("RD ⚡" / "RD +").
    case realDebrid(StremioTorrent)
    case torrent(StremioTorrent)

    public var quality: String? {
        switch self {
        case let .web(item): item.stream.quality
        case let .torbox(torrent), let .realDebrid(torrent), let .torrent(torrent): torrent.quality
        }
    }

    public var isTorrent: Bool {
        if case .torrent = self {
            return true
        }
        return false
    }
}

/// The stream picker's add-on groups.
public struct StremioAddonGroup: Sendable, Hashable {
    public var name: String
    public var picks: [StremioPick]

    public init(name: String, picks: [StremioPick]) {
        self.name = name
        self.picks = picks
    }

    public var hasWeb: Bool {
        picks.contains { !$0.isTorrent }
    }

    public var hasTorrents: Bool {
        picks.contains(where: \.isTorrent)
    }

    /// "1080p · 720p", or "3 streams".
    public var qualities: String {
        var seen: [String] = []
        for quality in picks.compactMap(\.quality) where !seen.contains(quality) {
            seen.append(quality)
        }
        return seen.isEmpty ? "\(picks.count) streams" : seen.joined(separator: " · ")
    }
}

public enum StremioStreamGroups {
    /// Add-on groups in add-on order, every group with a web/debrid stream before the torrent-only ones. Inside a
    /// group: web streams (best quality first), then TorBox choices, Real-Debrid choices, then P2P torrents.
    /// Torrents come only from `torrents` (pass none when torrent
    /// streaming is off or blocked).
    public static func groups(
        playable: [StremioPlayable],
        torrents: [StremioTorrent],
        torbox: [StremioTorrent] = [],
        torboxCached: Set<String> = [],
        realDebrid: [StremioTorrent] = []
    ) -> [StremioAddonGroup] {
        var names: [String] = []
        var web: [String: [StremioPlayable]] = [:]
        var torboxStreams: [String: [StremioTorrent]] = [:]
        var debrid: [String: [StremioTorrent]] = [:]
        var p2p: [String: [StremioTorrent]] = [:]
        func add(_ name: String) {
            if web[name] == nil, torboxStreams[name] == nil, debrid[name] == nil, p2p[name] == nil {
                names.append(name)
            }
        }
        for item in playable {
            let name = item.addonName ?? "Add-on"
            add(name)
            web[name, default: []].append(item)
        }
        for torrent in torbox {
            add(torrent.addonName)
            torboxStreams[torrent.addonName, default: []].append(torrent)
        }
        for torrent in realDebrid {
            add(torrent.addonName)
            debrid[torrent.addonName, default: []].append(torrent)
        }
        for torrent in torrents {
            add(torrent.addonName)
            p2p[torrent.addonName, default: []].append(torrent)
        }
        let height = { (quality: String?) in StreamRanker.qualityHeight(quality) ?? 0 }
        let byQualityThenSeeders = { (lhs: StremioTorrent, rhs: StremioTorrent) in
            let (left, right) = (height(lhs.quality), height(rhs.quality))
            return left != right ? left > right : (lhs.seeders ?? -1) > (rhs.seeders ?? -1)
        }
        let torboxOrder = { (lhs: StremioTorrent, rhs: StremioTorrent) in
            let leftCached = torboxCached.contains(lhs.infoHash)
            let rightCached = torboxCached.contains(rhs.infoHash)
            return leftCached != rightCached ? leftCached : byQualityThenSeeders(lhs, rhs)
        }
        let groups = names.map { name in
            let webPicks = stableSorted(web[name] ?? []) { height($0.stream.quality) > height($1.stream.quality) }
            let torboxPicks = stableSorted(torboxStreams[name] ?? [], by: torboxOrder)
            let realDebridPicks = stableSorted(debrid[name] ?? [], by: byQualityThenSeeders)
            let torrentPicks = stableSorted(p2p[name] ?? [], by: byQualityThenSeeders)
            return StremioAddonGroup(
                name: name,
                picks: webPicks.map(StremioPick.web) + torboxPicks.map(StremioPick.torbox)
                    + realDebridPicks.map(StremioPick.realDebrid) + torrentPicks.map(StremioPick.torrent)
            )
        }
        return groups.filter(\.hasWeb) + groups.filter { !$0.hasWeb }
    }

    private static func stableSorted<T>(_ items: [T], by before: (T, T) -> Bool) -> [T] {
        items.enumerated().sorted { lhs, rhs in
            if before(lhs.element, rhs.element) {
                return true
            }
            if before(rhs.element, lhs.element) {
                return false
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }
}
