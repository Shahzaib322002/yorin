import MediaCore
import SwiftUI

/// Settings › Library › Import: the trackers row and the Stremio row, which becomes the signed-in state (email,
/// Import again, Disconnect). The flow itself is the sheet (`StremioImportSheet`).
struct ImportSettingsSection: View {
    init(confirmingDisconnect: Binding<Bool>) {
        _confirmingDisconnect = confirmingDisconnect
    }

    @Environment(AppModel.self) private var app
    @Bindable private var importer = StremioImporter.shared
    private let account = StremioAccount.shared
    @Binding var confirmingDisconnect: Bool

    var body: some View {
        Section {
            NavigationLink {
                TrackerImportView()
            } label: {
                SettingsLabel("Import from trackers", systemImage: "square.and.arrow.down", color: .blue)
            }
            .accessibilityIdentifier("tracker-import")
            if account.isConnected {
                connected
            } else {
                Button { importer.begin(app: app) } label: {
                    HStack {
                        SettingsLabel(
                            "Import from Stremio", subtitle: "Library, watch progress and add-ons",
                            systemImage: "link", color: .indigo
                        )
                        newBadge
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("stremio-import")
            }
        } header: {
            Text("Import")
        } footer: {
            if account.isConnected {
                Text("Disconnect ends the session on Stremio and deletes its key from this iPhone. "
                    + "What you imported stays.")
            } else {
                Text("Add your AniList, MyAnimeList, Trakt and Simkl lists, or your Stremio library and progress. "
                    + "Yorin only reads; nothing changes on Stremio.")
            }
        }
        .themedRows()
        #if DEBUG
            .task { demoIfAsked() }
        #endif
    }

    private var newBadge: some View {
        Text("NEW")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(Color.novelsAccentText)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color.novelsAccentText.opacity(0.16), in: Capsule())
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var connected: some View {
        SettingsLabel("Stremio", subtitle: accountLine, systemImage: "link", color: .indigo)
        if importer.isImporting {
            Button { importer.showsSheet = true } label: {
                HStack {
                    ProgressView()
                    Text("Importing… \(importer.current)").lineLimit(1).foregroundStyle(.secondary)
                }
            }
        } else {
            Button("Import again") { importer.begin(app: app) }
                .foregroundStyle(Color.novelsAccentText)
                .accessibilityIdentifier("stremio-import-again")
        }
        Button("Disconnect", role: .destructive) { confirmingDisconnect = true }
            .accessibilityIdentifier("stremio-disconnect")
    }

    private var accountLine: String {
        var parts: [String] = []
        if let email = account.email, !email.isEmpty {
            parts.append(email)
        }
        if let last = account.lastImportAt {
            let day = Calendar.current.isDateInToday(last)
                ? "today" : last.formatted(.dateTime.day().month(.abbreviated))
            parts.append("last import \(day), \(last.formatted(date: .omitted, time: .shortened))")
        }
        return parts.isEmpty ? "Signed in" : parts.joined(separator: " · ")
    }

    #if DEBUG
        /// `-uitest-stremio-demo connected|link|preview|result`: canned states for screenshots.
        private func demoIfAsked() {
            let arguments = ProcessInfo.processInfo.arguments
            guard let index = arguments.firstIndex(of: "-uitest-stremio-demo"), arguments.indices.contains(index + 1)
            else { return }
            let state = arguments[index + 1]
            account.demoConnected(state == "connected")
            importer.demo(state)
        }
    #endif
}

/// The flow's sheet and the Disconnect confirmation, attached to the settings form (a `Section` can't host them).
struct StremioImportPresentation: ViewModifier {
    @Bindable private var importer = StremioImporter.shared
    @Binding var confirmingDisconnect: Bool

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $importer.showsSheet) {
                StremioImportSheet()
            }
            .confirmationDialog("Disconnect Stremio?", isPresented: $confirmingDisconnect, titleVisibility: .visible) {
                Button("Disconnect", role: .destructive) { importer.disconnect() }
            } message: {
                Text("This ends the session on Stremio and deletes its key from this iPhone. What you imported stays.")
            }
    }
}

/// The import flow in one sheet: link code, reading, preview, progress, result.
struct StremioImportSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Bindable private var importer = StremioImporter.shared

    var body: some View {
        NavigationStack {
            Group {
                switch importer.phase {
                case let .linking(link): StremioLinkView(link: link)
                case .loading: busy("Reading your Stremio library…")
                case .preview: StremioPreviewView()
                case let .importing(done, total): importing(done: done, total: total)
                case .finished: StremioResultView()
                case let .failed(message, again): failed(message, signInAgain: again)
                case .idle: Color.clear
                }
            }
            .themedBackground()
            .navigationTitle("Import from Stremio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if importer.phase != .finished {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") {
                            importer.dismiss()
                            dismiss()
                        }
                    }
                }
            }
        }
        .tint(Color.novelsAccentText)
        .onDisappear {
            if !importer.isImporting, importer.phase != .finished {
                importer.reset()
            }
            if importer.phase == .finished {
                importer.reset()
            }
        }
    }

    private func busy(_ text: String) -> some View {
        VStack(spacing: 14) {
            ProgressView()
            Text(text).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func importing(done: Int, total: Int) -> some View {
        VStack(spacing: 18) {
            ProgressView(value: Double(done), total: Double(max(total, 1)))
                .tint(Color.novelsAccentText)
            Text("Importing \(min(done + 1, total)) of \(total)").font(.headline)
            Text(importer.current).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            Text("It keeps going while you use the app.").font(.footnote).foregroundStyle(.secondary)
            Button("Stop") { importer.cancel() }.foregroundStyle(.red)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func failed(_ message: String, signInAgain: Bool) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle).foregroundStyle(.orange)
            Text(message).multilineTextAlignment(.center)
            Button(signInAgain ? "Sign in again" : "Try again") { importer.retry(app: app) }
                .buttonStyle(StremioPrimaryButtonStyle())
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The big accent button: the amber accent with dark text on dark themes, the darker amber with white text on light.
struct StremioPrimaryButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(scheme == .dark ? Color.novelsOnAccent : .white)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(
                scheme == .dark ? Color.novelsAccent : Color.novelsAccentText,
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// Rows in one themed card; put a `Divider()` between rows.
struct StremioCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .themedCard(padding: 0)
    }
}

struct StremioLinkView: View {
    let link: StremioLinkCode
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                header
                codeTiles
                qrCode
                Button("Open stremio.com") {
                    if let url = URL(string: link.link) {
                        openURL(url)
                    }
                }
                .buttonStyle(StremioPrimaryButtonStyle())
                .accessibilityIdentifier("stremio-open")
                waiting
                Text("Your password stays on stremio.com. Not affiliated with Stremio.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .padding(.top, 24)
            }
            .padding(16)
        }
    }

    private var header: some View {
        VStack(spacing: 14) {
            Image(systemName: "link")
                .font(.title2.weight(.semibold))
                .foregroundStyle(Color.novelsAccentText)
                .frame(width: 54, height: 54)
                .background(
                    Color.novelsAccentText.opacity(0.14),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .accessibilityHidden(true)
            Text("Sign in on stremio.com").font(.title2.weight(.heavy))
            Text("Go to link.stremio.com, sign in and enter this code. Yorin carries on by itself.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
    }

    private var codeTiles: some View {
        let characters = link.code.map(String.init)
        return HStack(spacing: 10) {
            ForEach(Array(characters.enumerated()), id: \.offset) { _, character in
                Text(character)
                    .font(.system(size: 34, weight: .heavy, design: .rounded))
                    .frame(maxWidth: 60, minHeight: 68)
                    .themedCard(padding: 0, cornerRadius: 14)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Code \(characters.joined(separator: " "))")
    }

    private var qrCode: some View {
        VStack(spacing: 8) {
            QRCodeImage(text: link.link)
                .frame(width: 130, height: 130)
                .padding(10)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text("Or scan it with another device").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var waiting: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                ProgressView()
                Text("Waiting for Stremio\u{2026}").font(.subheadline).foregroundStyle(.secondary)
            }
            Text("The code works for 10 minutes.").font(.caption).foregroundStyle(.secondary)
        }
        .padding(.top, 4)
    }
}

struct StremioPreviewView: View {
    @Environment(AppModel.self) private var app
    @Bindable private var importer = StremioImporter.shared

    var body: some View {
        let preview = importer.preview
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Found in your Stremio library").font(.title2.weight(.heavy))
                    if !preview.email.isEmpty {
                        Text("Signed in as \(preview.email)").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 10) {
                    tile(preview.movies, "Movies")
                    tile(preview.shows, "Shows")
                    tile(preview.anime, "Anime")
                }
                StremioCard {
                    stat("In progress", preview.inProgress)
                    Divider()
                    stat("Episodes watched", preview.episodesWatched)
                    Divider()
                    stat("Can\u{2019}t be placed", preview.cantPlace)
                }
                Text("Titles with an id Yorin doesn\u{2019}t know are counted and skipped.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4)
                CardHeader("Import")
                StremioCard {
                    choice(
                        "Library", "\(preview.libraryCount) titles saved in Stremio", "books.vertical.fill", .blue,
                        $importer.importLibrary
                    )
                    Divider()
                    choice(
                        "Watch progress", "Watched episodes and resume points", "clock.fill", .indigo,
                        $importer.importProgress
                    )
                    Divider()
                    choice(
                        "Add-ons (\(preview.addons))", "Cinemeta and ones you have are skipped",
                        "puzzlepiece.extension.fill", .gray, $importer.importAddons
                    )
                }
                Text("Nothing in your library is removed or marked unwatched.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4)
                Button("Import") { importer.start(app: app) }
                    .buttonStyle(StremioPrimaryButtonStyle())
                    .accessibilityIdentifier("stremio-import-start")
                    .padding(.top, 4)
            }
            .padding(16)
        }
    }

    private func tile(_ value: Int, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value.formatted()).font(.title.weight(.heavy).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .themedCard(padding: 12, cornerRadius: 14)
        .accessibilityElement(children: .combine)
    }

    private func stat(_ title: String, _ value: Int) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value.formatted()).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(.horizontal, 16).frame(minHeight: 44)
    }

    private func choice(
        _ title: String, _ subtitle: String, _ icon: String, _ color: Color, _ isOn: Binding<Bool>
    ) -> some View {
        Toggle(isOn: isOn) {
            SettingsLabel(title, subtitle: subtitle, systemImage: icon, color: color)
        }
        .tint(.green)
        .padding(.horizontal, 16).padding(.vertical, 8)
    }
}

struct StremioResultView: View {
    @Bindable private var importer = StremioImporter.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showingSkipped = false

    var body: some View {
        let result = importer.result
        ScrollView {
            VStack(spacing: 14) {
                Image(systemName: "checkmark")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(Color.novelsAccentText)
                    .accessibilityHidden(true)
                Text("Imported from Stremio").font(.title2.weight(.heavy))
                Text("Your titles, watched episodes and resume points are in your library.")
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                StremioCard {
                    line("Added to library", nil, result.added)
                    Divider()
                    line("Already in library", "Kept where they were, progress merged", result.alreadyThere)
                    Divider()
                    line("Episodes marked watched", nil, result.episodesWatched)
                    Divider()
                    line("Resume points", nil, result.resumePoints)
                    Divider()
                    line(
                        "Add-ons added",
                        result.addonsSkipped > 0
                            ? "\(result.addonsSkipped) skipped: Cinemeta and ones you have" : nil,
                        result.addonsAdded
                    )
                }
                if !result.skippedTitles.isEmpty {
                    CardHeader("Skipped \u{00B7} \(result.skippedTitles.count)")
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(result.skippedTitles.count) titles couldn\u{2019}t be placed")
                            Text("Their ids aren\u{2019}t ones Yorin knows").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Show skipped") { showingSkipped = true }
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(Color.novelsAccentText)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(Color.novelsAccentText.opacity(0.16), in: Capsule())
                    }
                    .themedCard(padding: 14, cornerRadius: 14)
                }
                Text("Import again later brings only what changed in Stremio since today.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4)
                Button("Done") {
                    importer.reset()
                    dismiss()
                }
                .buttonStyle(StremioPrimaryButtonStyle())
                .accessibilityIdentifier("stremio-import-done")
            }
            .padding(16)
        }
        .sheet(isPresented: $showingSkipped) { skipped }
    }

    private func line(_ title: String, _ subtitle: String?, _ value: Int) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(value.formatted()).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 44)
    }

    private var skipped: some View {
        NavigationStack {
            List(Array(importer.result.skippedTitles.enumerated()), id: \.offset) { _, title in
                Text(title)
            }
            .navigationTitle("Skipped")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showingSkipped = false } } }
        }
    }
}
