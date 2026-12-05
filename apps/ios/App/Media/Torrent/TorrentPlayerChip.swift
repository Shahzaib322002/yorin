import SwiftUI

/// The player's P2P chip while a torrent plays (the desktop's chip): "P2P · Finding peers…", "P2P · 12 peers ·
/// 3.4 MB/s", "P2P · VPN lost: paused". Refreshed every two seconds while the controls show.
struct TorrentPlayerChip: View {
    let url: String
    var compact = false
    @State private var status: TorrentStreamStatus?

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
            Text("P2P").fontWeight(.bold)
            if let status, !compact || status.vpnLost || status.phase == .findingPeers {
                Text(status.line).lineLimit(1)
            }
        }
        .font(.caption)
        .foregroundStyle(.white)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background((status?.vpnLost == true ? Color.red : Color.orange).opacity(0.4), in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Peer-to-peer torrent. " + (status?.line ?? ""))
        .task(id: url) {
            while !Task.isCancelled {
                status = await TorrentStreaming.shared.status(url: url)
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}
