import SourceRuntime
import SwiftUI

/// Settings › Sources › Manga and Anime, "On this iPhone" (boards ios-ExtOff, ios-ExtDownloading, ios-ExtOn,
/// ios-ExtFailed in
/// docs/design/ios-on-device-extensions): the beta switch and the runtime's download and state. Installed
/// extensions and repositories are listed like any other, in Browse and under Extension repositories.
struct LocalExtensionsSection: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    private var hub: LocalExtensionsHub {
        app.localExtensions
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("ON THIS IPHONE")
                .font(.caption.weight(.semibold))
                .tracking(0.7)
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 20)
                .padding(.bottom, 6)
            VStack(spacing: 0) {
                switchRow
                // Board ios-ExtFailed: the callout and its button across the card, under the switch.
                if hub.enabled, let failure = failureState {
                    self.failure(
                        failure.title,
                        reason: failure.reason,
                        action: failure.action,
                        perform: failure.perform
                    )
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
                }
            }
            .sourcesCard()
            .padding(.horizontal, 16)
            Text(footnote)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 20)
                .padding(.top, 8)
            if hub.enabled, case .failed = hub.runtime, hub.download.installed != nil {
                redownload
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 14)
    }

    private var footnote: String {
        switch hub.runtime {
        case .notInBuild:
            return "This build doesn't include the extension runtime yet. It comes in a later beta."
        case _ where hub.isPaused:
            let count = hub.installed.count
            return (count == 1 ? "1 extension is" : "\(count) extensions are")
                + " paused until it starts. Your library and progress are safe."
        case .needsRuntime where hub.download.isBusy:
            return "You can leave this page. The download carries on while \(Brand.name) is open."
        default:
            return "Beta: some extensions don't work on iPhone yet. Your library and reading progress are never affected."
        }
    }

    /// Board ios-ExtFailed's second button: when trying again doesn't help, a fresh copy of the runtime.
    private var redownload: some View {
        VStack(spacing: 6) {
            Button { hub.redownloadRuntime() } label: {
                Text("Download the runtime again")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .foregroundStyle(palette.readableAccent(on: palette.background))
                    .background(
                        palette.primary.opacity(0.14),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("localExtensions.redownload")
            Text(
                "Use this if trying again doesn't help: it replaces the \(Self.megabytes(hub.runtimeBytes ?? 0)) runtime."
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
    }

    private var switchRow: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "iphone")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Color.indigo, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("Run extensions on this iPhone").font(.body.weight(.semibold))
                    Text("BETA")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.4)
                        .foregroundStyle(palette.readableAccent(on: palette.background))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(palette.primary.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
                        .accessibilityLabel("beta")
                }
                Text(hub.enabled
                    ? "Mihon and Aniyomi extensions run here, with no computer or server."
                    : "Runs Mihon and Aniyomi extensions here, with no computer or server.\(sizeLine)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if hub.enabled {
                    statusLine.padding(.top, 4)
                }
            }
            Spacer(minLength: 8)
            Toggle("Run extensions on this iPhone (beta)", isOn: Binding(
                get: { hub.enabled },
                set: { on in Task { await hub.setEnabled(on) } }
            ))
            .labelsHidden()
            .disabled(!hub.isInBuild)
            .accessibilityIdentifier("localExtensions.toggle")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var sizeLine: String {
        guard hub.isInBuild else { return "" }
        if hub.download.installed == nil, LocalExtensionJVM.bundledFiles == nil {
            return hub.runtimeBytes.map { " Turning it on downloads about \(Self.megabytes($0))." }
                ?? " Turning it on downloads the runtime."
        }
        return hub.runtimeBytes.map { " The runtime takes \(Self.megabytes($0))." } ?? ""
    }

    @ViewBuilder
    private var statusLine: some View {
        switch hub.runtime {
        case .ready:
            status("Ready · starts when you open a source", color: .green)
        case .starting:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Starting…").font(.caption).foregroundStyle(.secondary)
            }
        case let .running(times):
            status(
                times.map { "Running · started in \(Self.seconds($0.vmMilliseconds + $0.hostMilliseconds))" }
                    ?? "Running",
                color: .green
            )
        case .failed:
            EmptyView()
        case .needsRuntime:
            downloadStatus
        case .off, .notInBuild:
            EmptyView()
        }
    }

    /// Board ios-ExtDownloading, and the download's failure.
    @ViewBuilder
    private var downloadStatus: some View {
        let download = hub.download
        switch download.state {
        case .idle:
            Button("Download the runtime") { hub.downloadRuntime() }
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.readableAccent(on: palette.background))
        case .failed:
            EmptyView()
        case .checking, .downloading, .verifying:
            VStack(alignment: .leading, spacing: 8) {
                Text(downloadTitle).font(.caption).foregroundStyle(.secondary)
                ProgressView(value: downloadFraction)
                    .tint(palette.primary)
                HStack {
                    Text(downloadProgress).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel") { download.cancel() }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.readableAccent(on: palette.background))
                        .accessibilityIdentifier("localExtensions.cancelDownload")
                }
                Label("Checked against \(Brand.name)'s signing key before it runs", systemImage: "checkmark.shield")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .contain)
        }
    }

    private struct FailureState {
        var title: String
        var reason: String
        var action: String
        var perform: () -> Void
    }

    /// The runtime failed to start, or its download failed.
    private var failureState: FailureState? {
        let hub = hub
        if case let .failed(reason) = hub.runtime {
            return FailureState(title: "Couldn't start the extension runtime", reason: reason, action: "Try again") {
                Task { await hub.start() }
            }
        }
        if case .needsRuntime = hub.runtime, case let .failed(reason) = hub.download.state {
            return FailureState(title: "Couldn't download the extension runtime", reason: reason, action: "Retry") {
                hub.downloadRuntime()
            }
        }
        return nil
    }

    /// The callout's red, dark enough for 4.5:1 on its tint in light mode.
    private var calloutRed: Color {
        colorScheme == .dark ? Color(red: 1, green: 0.45, blue: 0.42) : Color(red: 0.72, green: 0.1, blue: 0.1)
    }

    private var downloadTitle: String {
        switch hub.download.state {
        case .checking:
            hub.download.isOutdated ? "Updating extensions on this iPhone…" : "Checking the extension runtime…"
        case .verifying: "Checking and unpacking…"
        default: hub.download.isOutdated ? "Updating extensions on this iPhone…" : "Downloading the extension runtime…"
        }
    }

    private var downloadFraction: Double? {
        guard case let .downloading(received, total) = hub.download.state, total > 0 else { return nil }
        return min(1, Double(received) / Double(total))
    }

    private var downloadProgress: String {
        guard case let .downloading(received, total) = hub.download.state else {
            return hub.runtimeBytes.map(Self.megabytes) ?? ""
        }
        let mb = { (bytes: Int64) in Int((Double(bytes) / 1_000_000).rounded()) }
        var text = "\(mb(received)) of \(mb(total)) MB"
        if let left = hub.download.secondsLeft {
            text += left < 60 ? " · about \(max(left, 1)) s left" : " · about \(left / 60 + 1) min left"
        }
        return text
    }

    /// The red callout and its button (board ios-ExtFailed).
    private func failure(
        _ title: String,
        reason: String,
        action: String = "Try again",
        perform: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(calloutRed)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(calloutRed)
                    Text(reason).font(.caption).foregroundStyle(.primary)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityElement(children: .combine)
            Button(action: perform) {
                Text(action)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(palette.onPrimary)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(palette.primary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("localExtensions.retry")
        }
    }

    private func status(_ text: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.caption).foregroundStyle(.secondary)
        }
    }

    static func megabytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func seconds(_ milliseconds: Double) -> String {
        milliseconds < 1000 ? "\(Int(milliseconds.rounded())) ms" : String(format: "%.1f s", milliseconds / 1000)
    }
}
