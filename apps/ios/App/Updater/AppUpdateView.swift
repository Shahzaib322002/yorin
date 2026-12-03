import SwiftUI

extension View {
    /// Checks for an app update on launch and on every return to the foreground (throttled), and
    /// shows the update sheet once onboarding, What's new and any other sheet are out of the way.
    func appUpdateSheet() -> some View {
        modifier(AppUpdatePresenter())
    }
}

private struct AppUpdatePresenter: ViewModifier {
    @State private var updater = AppUpdater.shared
    @State private var onboarding = Onboarding.shared
    @State private var whatsNew = WhatsNew.shared
    @State private var attempt: Task<Void, Never>?
    @Environment(\.scenePhase) private var scenePhase

    private var isTesting: Bool {
        Onboarding.Launch.current.isTesting
    }

    func body(content: Content) -> some View {
        content
            .task {
                guard !isTesting else { return }
                // An update found earlier shows even when no check is due.
                presentPending()
                await updater.check(throttle: UpdateConfig.launchThrottle)
                presentPending()
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active, !isTesting else { return }
                presentPending()
                Task {
                    await updater.check()
                    presentPending()
                }
            }
            .onChange(of: onboarding.phase) { _, _ in presentPending() }
            .onChange(of: whatsNew.presented) { _, _ in presentPending() }
            .sheet(item: $updater.presented, onDismiss: { updater.snooze() }, content: { update in
                AppUpdateView(update: update).formSheetSizing()
            })
    }

    /// Shows the known update once onboarding and What's new are gone and nothing else is presented.
    /// Presenting while another sheet is still animating away (What's new's Done) is silently dropped
    /// by UIKit, so it waits for the screen to be free, for up to 20 seconds; the next foreground
    /// tries again.
    private func presentPending() {
        guard !isTesting else { return }
        attempt?.cancel()
        attempt = Task { @MainActor in
            for _ in 0 ..< 40 {
                guard !Task.isCancelled, let update = updater.presentable, updater.presented == nil,
                      onboarding.phase == .hidden, whatsNew.presented == nil else { return }
                if !Self.isPresentingSomething {
                    updater.presented = update
                    return
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    /// Whether a sheet or cover is on screen (or still animating in or out) in the key window.
    private static var isPresentingSomething: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .filter(\.isKeyWindow)
            .contains { $0.rootViewController?.presentedViewController != nil }
    }
}

/// The update sheet: version, release date, the notes as Markdown, and the install, skip and later buttons.
struct AppUpdateView: View {
    let update: AppUpdate

    @Environment(\.dismiss) private var dismiss
    @State private var updater = AppUpdater.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    Divider()
                    ReleaseNotesText(markdown: update.notes)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .safeAreaInset(edge: .bottom) { buttons }
            .navigationTitle("Update available")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(Brand.name) \(update.displayVersion)").font(.title2.weight(.bold))
            if let date = update.release.publishedAt {
                Text("Released \(date.formatted(date: .long, time: .omitted))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Text("Installed: \(Bundle.main.versionWithBuild)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var buttons: some View {
        VStack(spacing: 10) {
            Button {
                updater.install(update)
                updater.dismiss()
            } label: {
                Text("Install with SideStore").font(.headline).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            HStack {
                Button("Skip this version") { updater.skip(update) }
                Spacer()
                Button("Later") { updater.dismiss() }
            }
            .padding(.horizontal, 4)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
    }
}

/// GitHub release notes: headings, bullet lists and paragraphs as blocks, with inline Markdown
/// (bold, italics, code, links) inside each.
struct ReleaseNotesText: View {
    let markdown: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("No release notes.").foregroundStyle(.secondary)
            }
            ForEach(Array(ReleaseNotesBlock.parse(markdown).enumerated()), id: \.offset) { _, block in
                switch block {
                case let .heading(level, text):
                    Text(Self.inline(text))
                        .font(level <= 2 ? .title3.weight(.semibold) : .headline)
                        .padding(.top, 6)
                case let .bullet(text):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•")
                        Text(Self.inline(text))
                    }
                case let .paragraph(text):
                    Text(Self.inline(text))
                }
            }
        }
        .textSelection(.enabled)
    }

    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

enum ReleaseNotesBlock: Equatable {
    case heading(Int, String)
    case bullet(String)
    case paragraph(String)

    static func parse(_ markdown: String) -> [ReleaseNotesBlock] {
        var blocks: [ReleaseNotesBlock] = []
        var paragraph: [String] = []
        func flush() {
            if !paragraph.isEmpty {
                blocks.append(.paragraph(paragraph.joined(separator: " ")))
                paragraph = []
            }
        }
        for raw in markdown.replacingOccurrences(of: "\r\n", with: "\n").split(
            separator: "\n",
            omittingEmptySubsequences: false
        ) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flush()
            } else if line.hasPrefix("#") {
                flush()
                let level = line.prefix { $0 == "#" }.count
                blocks.append(.heading(level, line.dropFirst(level).trimmingCharacters(in: .whitespaces)))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
                flush()
                blocks.append(.bullet(String(line.dropFirst(2))))
            } else {
                paragraph.append(line)
            }
        }
        flush()
        return blocks
    }
}

/// Settings → About: the automatic check switch and a forced check with its result.
struct AppUpdateSettingsSection: View {
    @State private var updater = AppUpdater.shared

    var body: some View {
        Section {
            Button {
                Task { await updater.check(force: true) }
            } label: {
                HStack {
                    SettingsLabel("Check for updates", systemImage: "arrow.down.circle.fill", color: .blue)
                        .foregroundStyle(.primary)
                    Spacer()
                    statusView
                }
            }
            .disabled(updater.status == .checking || !updater.isConfigured)
            Toggle(isOn: $updater.automaticEnabled) {
                SettingsLabel("Automatically check for updates", systemImage: "clock.arrow.circlepath", color: .teal)
            }
            if updater.isConfigured, updater.sourceURL != nil {
                Button {
                    updater.addSource()
                } label: {
                    SettingsLabel("Add \(Brand.name) to SideStore", systemImage: "plus.app.fill", color: .purple)
                        .foregroundStyle(.primary)
                }
            }
        } footer: {
            Text(
                "Installed: \(Bundle.main.versionWithBuild). Updates install through SideStore (or AltStore). "
                    + "Adding \(Brand.name) as a SideStore source also lets SideStore update it."
            )
        }
        .themedRows()
    }

    @ViewBuilder
    private var statusView: some View {
        switch updater.status {
        case .idle:
            EmptyView()
        case .checking:
            ProgressView()
        case .upToDate:
            Text("Up to date").foregroundStyle(.secondary)
        case let .available(update):
            Text(update.displayVersion).foregroundStyle(.secondary)
        case let .failed(message):
            Text(message)
                .font(.footnote)
                .foregroundStyle(.red)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
        }
    }
}
