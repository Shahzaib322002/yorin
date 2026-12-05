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
    /// "Download from another source…" (titles that choose where to download from).
    var chooseSource: (() -> Void)?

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
                if let chooseSource {
                    Button("Download from another source…", systemImage: "arrow.triangle.branch") {
                        chooseSource()
                    }
                }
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
    var chooseSource: (() -> Void)?

    private var item: MediaDownloadItem? {
        MediaDownloadCenter.shared.item(episodeID: episodeID)
    }

    var body: some View {
        if let item {
            Menu {
                MediaDownloadActions(item: item, chooseSource: chooseSource)
            } label: {
                MediaDownloadGlyph(item: item)
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
            }
            .accessibilityLabel("Download, \(MediaDownloadCenter.shared.statusText(for: item))")
        } else {
            Button(action: start) {
                MediaDownloadGlyph(item: nil)
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Download")
            .contextMenu {
                if let chooseSource {
                    Button("Download from…", systemImage: "arrow.down.circle", action: chooseSource)
                }
            }
        }
    }
}

/// The movie page's download control under Play, one card in each state: "Download" (with the source it downloads
/// from, and a way to change it), "Preparing" / "Queued" / "Downloading 42%" with a progress bar and its menu,
/// "Downloaded · 1.4 GB", or "Download failed" with the reason and Retry / Choose source right there.
struct MediaMovieDownloadButton: View {
    let episodeID: Int64
    /// The remembered "Download from…" source, shown under "Download".
    var source: String?
    let start: () -> Void
    var chooseSource: (() -> Void)?

    @Environment(\.palette) private var palette

    private var item: MediaDownloadItem? {
        MediaDownloadCenter.shared.item(episodeID: episodeID)
    }

    var body: some View {
        Group {
            if let item, item.phase == .failed {
                failed(item)
            } else if let item {
                Menu {
                    MediaDownloadActions(item: item, chooseSource: chooseSource)
                } label: {
                    card(item: item)
                }
            } else {
                HStack(spacing: 8) {
                    Button(action: start) {
                        card(item: nil)
                    }
                    .buttonStyle(.plain)
                    if let chooseSource, source != nil {
                        Menu {
                            Button("Change download source…", systemImage: "arrow.triangle.branch") {
                                chooseSource()
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.subheadline.weight(.semibold))
                                .frame(width: 46, height: 52)
                                .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                        }
                        .accessibilityLabel("Download options")
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .animation(.easeInOut(duration: 0.2), value: item?.phase)
    }

    private func title(_ item: MediaDownloadItem?) -> String {
        guard let item else { return "Download" }
        return switch item.phase {
        case .downloading: MediaDownloadCenter.shared.movieTitle(for: item)
        default: item.movieTitle
        }
    }

    /// The quiet second line: the source, the percentage and size, or the waiting reason.
    private func detail(_ item: MediaDownloadItem?) -> String? {
        guard let item else {
            return source.map { "From \($0)" } ?? (chooseSource != nil ? "Choose where to download from" : nil)
        }
        switch item.phase {
        case .downloading:
            let percent = "\(Int((item.progress * 100).rounded(.down)))%"
            if let expected = item.expectedBytes, expected > 0 {
                return "\(percent) · \(formattedSize(item.bytes)) of \(formattedSize(expected))"
            }
            return percent
        case .paused:
            return "\(Int((item.progress * 100).rounded(.down)))% · tap to resume"
        case .downloaded:
            return item.streamLabel.map { "From \($0)" }
        default:
            return item.streamLabel
        }
    }

    private func card(item: MediaDownloadItem?) -> some View {
        HStack(spacing: 12) {
            MediaDownloadGlyph(item: item, size: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(title(item))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let line = detail(item) {
                    Text(line)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if item?.phase == .downloaded {
                Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .background(palette.primary.opacity(item == nil ? 0.12 : 0.08), in: RoundedRectangle(cornerRadius: 14))
        .overlay(alignment: .bottom) {
            if let item, item.phase == .downloading || item.phase == .paused {
                GeometryReader { geometry in
                    Capsule()
                        .fill(palette.primary.opacity(item.phase == .paused ? 0.4 : 0.9))
                        .frame(width: geometry.size.width * item.progress, height: 3)
                }
                .frame(height: 3)
                .padding(.horizontal, 14)
                .padding(.bottom, 5)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title(item), detail(item)].compactMap(\.self).joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
    }

    private func failed(_ item: MediaDownloadItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Download failed").font(.subheadline.weight(.semibold))
                    Text(item.error ?? "Something went wrong.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button {
                    MediaDownloadCenter.shared.delete(item.id)
                } label: {
                    Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss")
            }
            HStack(spacing: 8) {
                pill("Retry", image: "arrow.clockwise") { MediaDownloadCenter.shared.retry(item.id) }
                if let chooseSource {
                    pill("Choose source", image: "arrow.triangle.branch", action: chooseSource)
                }
            }
        }
        .padding(14)
        .background(.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
    }

    private func pill(_ title: String, image: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: image)
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(palette.primary.opacity(0.14), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
