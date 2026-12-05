import MediaCore
import SwiftUI

/// Settings › Watching › Torrent streaming (the desktop's TorrentSettings). On by default; "Only with a VPN" is opt-in
/// (when on, torrent streams stay hidden without a VPN); the plain explanation (P2P, your IP address) shows once, the first
/// time a torrent stream is picked (`StremioStreamPicker`). Upload is off, nothing is seeded after playback, and the
/// data is deleted when the player closes. Settings search finds this page ("torrent", "P2P", "magnet", "VPN").
struct TorrentSettingsView: View {
    @Bindable var settings: TorrentSettings = .shared
    private let streaming = TorrentStreaming.shared
    @State private var cacheBytes: Int64?

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $settings.enabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Torrent streaming")
                        Text("Peer-to-peer (P2P)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("settings.torrent.enabled")
            } footer: {
                Text("Plays the torrent and magnet streams your Stremio add-ons already return, only when you pick "
                    + "one (no torrent search, never automatic, never downloads). Debrid and other web streams "
                    + "always come first. The first torrent you pick explains what P2P shares, your IP address "
                    + "included.")
            }
            .themedRows()
            if settings.enabled {
                Section {
                    Toggle(isOn: $settings.requireVPN) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Only with a VPN")
                            Text(vpnLine).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("settings.torrent.vpn")
                    Picker("Upload", selection: $settings.uploadKbps) {
                        ForEach(TorrentSettings.uploadChoices, id: \.self) { kbps in
                            Text(kbps == 0 ? "Off" : "\(kbps) KB/s").tag(kbps)
                        }
                    }
                    Picker("Cache size", selection: $settings.cacheGB) {
                        ForEach(TorrentSettings.cacheChoices, id: \.self) { Text("\($0) GB").tag($0) }
                    }
                    Button("Clear torrent cache", role: .destructive) {
                        Task {
                            _ = await streaming.clearCache()
                            cacheBytes = await streaming.cacheBytes()
                        }
                    }
                    .disabled((cacheBytes ?? 0) == 0)
                } footer: {
                    Text("The VPN check is best effort: it looks for a VPN tunnel (WireGuard, OpenVPN, IKEv2 and "
                        + "the usual VPN apps). If the VPN drops while a torrent plays, the torrent pauses. Upload "
                        + "is off unless you pick a cap, and stops with playback; the torrent's data is deleted as "
                        + "soon as the player closes. Older torrents' data goes first when the cache is full."
                        + (cacheBytes.map { " In the cache now: \(formattedSize($0))." } ?? ""))
                }
                .themedRows()
            }
        }
        .navigationTitle("Torrent streaming")
        .themedBackground()
        .task(id: settings.enabled) {
            guard settings.enabled else { return }
            cacheBytes = await streaming.cacheBytes()
            // The settings line follows the VPN while the page is open.
            while !Task.isCancelled {
                streaming.refreshVPN()
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .accessibilityIdentifier("settings.torrent")
    }

    private var vpnLine: String {
        guard settings.requireVPN else { return "Torrents start without a VPN" }
        if streaming.vpn.active {
            return "VPN detected" + (streaming.vpn.interface.map { " (\($0))" } ?? "")
        }
        return "No VPN detected: torrent streams stay hidden"
    }
}

/// The one-time explanation, shown the first time a torrent stream is picked: "Play" accepts it and plays.
struct TorrentExplanationSheet: View {
    let accept: () -> Void
    let cancel: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Before you play a torrent").font(.title3.weight(.semibold))
                    point("person.2.fill", "The video is downloaded from other people while you watch.")
                    point(
                        "eye.fill",
                        "BitTorrent shares pieces back, and "
                            + "**your IP address is visible to everyone else in the swarm**."
                    )
                    point(
                        "exclamationmark.triangle.fill",
                        "Depending on where you live, this can get you notices from your internet provider or fines "
                            + "for copyrighted content."
                    )
                    point(
                        "lock.shield.fill",
                        "A debrid service or a VPN avoids that. To play torrents only while a VPN is connected, turn on "
                            + "Only with a VPN in Settings › Watching › Torrent streaming."
                    )
                }
                .padding(20)
            }
            .navigationTitle("Torrent streaming")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: cancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Play", action: accept)
                        .accessibilityIdentifier("torrent.explain.accept")
                }
            }
        }
    }

    /// `text` may use **bold** (Markdown).
    private func point(_ systemImage: String, _ text: String) -> some View {
        Label {
            Text(LocalizedStringKey(text)).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: systemImage).foregroundStyle(.orange)
        }
    }
}
