import MangaData
import MediaCore
import SwiftUI

extension MediaDownloadItem {
    /// The status line: "Preparing", "Queued", "42%", "Waiting for Wi-Fi", "Paused", the error, "1.4 GB".
    var statusText: String {
        switch phase {
        case .preparing: "Preparing"
        case .queued: "Queued"
        case .downloading: "\(Int((progress * 100).rounded(.down)))%"
        case .waiting: waitingForWiFi ? "Waiting for Wi-Fi" : "Waiting for a connection"
        case .paused: "Paused"
        case .failed: error ?? "Download failed"
        case .downloaded: formattedSize(bytes)
        }
    }

    /// The movie page's button title.
    var movieTitle: String {
        switch phase {
        case .preparing: "Preparing"
        case .queued: "Queued"
        case .downloading: "Downloading · \(Int((progress * 100).rounded(.down)))%"
        case .waiting: waitingForWiFi ? "Waiting for Wi-Fi" : "Waiting for a connection"
        case .paused: "Paused"
        case .failed: "Download failed"
        case .downloaded: "Downloaded · \(formattedSize(bytes))"
        }
    }

    var kind: ShowKind {
        ShowKind(kind: MediaKind(rawValue: mediaKind) ?? .anime)
    }
}

/// The glyph of a download's phase: a dim arrow before anything happens, a spinner while preparing or queued, a
/// progress ring with a stop square, a clock while waiting, a dim ring with a pause glyph, a red mark, and a filled
/// check in the page's accent once downloaded.
struct MediaDownloadGlyph: View {
    let item: MediaDownloadItem?
    var size: CGFloat = 22

    @Environment(\.palette) private var palette

    var body: some View {
        Group {
            switch item?.phase {
            case nil:
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: size - 4))
                    .foregroundStyle(.primary.opacity(0.45))
            case .preparing, .queued:
                ProgressView().controlSize(.small)
            case .downloading:
                ring(progress: item?.progress ?? 0, dim: false) {
                    RoundedRectangle(cornerRadius: 1.5).fill(palette.primary).frame(
                        width: size * 0.3,
                        height: size * 0.3
                    )
                }
            case .waiting:
                Image(systemName: "clock")
                    .font(.system(size: size - 5, weight: .medium))
                    .foregroundStyle(.secondary)
            case .paused:
                ring(progress: item?.progress ?? 0, dim: true) {
                    Image(systemName: "pause.fill").font(.system(size: size * 0.32, weight: .bold))
                        .foregroundStyle(.secondary)
                }
            case .failed:
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: size - 4))
                    .foregroundStyle(.red)
            case .downloaded:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: size - 4))
                    .foregroundStyle(palette.primary)
            }
        }
        .frame(width: size, height: size)
        .animation(.easeInOut(duration: 0.2), value: item?.phase)
    }

    private func ring(progress: Double, dim: Bool, @ViewBuilder center: () -> some View) -> some View {
        ZStack {
            Circle().stroke(.primary.opacity(0.15), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: max(0.02, progress))
                .stroke(
                    dim ? AnyShapeStyle(.secondary) : AnyShapeStyle(palette.primary),
                    style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.25), value: progress)
            center()
        }
        .padding(1.5)
    }
}

/// The actions a started download offers, for its menu.
struct MediaDownloadActions: View {
    let item: MediaDownloadItem
    var play: (() -> Void)?

    private var center: MediaDownloadCenter {
        .shared
    }

    var body: some View {
        switch item.phase {
        case .preparing:
            cancel
        case .queued, .downloading, .waiting:
            Button("Pause", systemImage: "pause") { center.pause(item.id) }
            cancel
        case .paused:
            Button("Resume", systemImage: "arrow.down") { center.resume(item.id) }
            cancel
        case .failed:
            Section(item.error ?? "Download failed") {
                Button("Retry", systemImage: "arrow.clockwise") { center.retry(item.id) }
                cancel
            }
        case .downloaded:
            if let play {
                Button("Play", systemImage: "play.fill", action: play)
            }
            Button("Delete download", systemImage: "trash", role: .destructive) {
                Haptics.play(.toggle)
                center.delete(item.id)
            }
        }
    }

    private var cancel: some View {
        Button("Cancel download", systemImage: "xmark", role: .destructive) { center.delete(item.id) }
    }
}

/// The button on the right of an episode row: tap to download; once started, a menu with the phase's actions.
struct MediaEpisodeDownloadButton: View {
    let episodeID: Int64
    let start: () -> Void

    private var item: MediaDownloadItem? {
        MediaDownloadCenter.shared.item(episodeID: episodeID)
    }

    var body: some View {
        if let item {
            Menu {
                MediaDownloadActions(item: item)
            } label: {
                MediaDownloadGlyph(item: item)
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
            }
            .accessibilityLabel("Download, \(item.statusText)")
        } else {
            Button(action: start) {
                MediaDownloadGlyph(item: nil)
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Download")
        }
    }
}

/// The movie page's outlined button under Play: "Download", "Downloading · 42%", "Downloaded · 1.4 GB" …
struct MediaMovieDownloadButton: View {
    let episodeID: Int64
    let start: () -> Void

    @Environment(\.palette) private var palette

    private var item: MediaDownloadItem? {
        MediaDownloadCenter.shared.item(episodeID: episodeID)
    }

    var body: some View {
        Group {
            if let item {
                Menu {
                    MediaDownloadActions(item: item)
                } label: {
                    label(item.movieTitle, item: item)
                }
            } else {
                Button(action: start) {
                    label("Download", item: nil)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
    }

    private func label(_ title: String, item: MediaDownloadItem?) -> some View {
        HStack(spacing: 10) {
            MediaDownloadGlyph(item: item, size: 20)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(item?.phase == .failed ? Color.red : Color.primary)
                .monospacedDigit()
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 46)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(palette.primary.opacity(0.5), lineWidth: 1.2)
        }
        .overlay(alignment: .bottom) {
            if let item, item.phase == .downloading || item.phase == .paused {
                GeometryReader { geometry in
                    Capsule()
                        .fill(palette.primary.opacity(item.phase == .paused ? 0.4 : 0.9))
                        .frame(width: geometry.size.width * item.progress, height: 2.5)
                }
                .frame(height: 2.5)
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isButton)
    }
}
