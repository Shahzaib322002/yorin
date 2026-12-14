import MangaCore
import MangaData
import MediaCore
import MediaRuntime
import SwiftUI
import UIKit
import VisionKit

/// Settings › Send to TV: scans the Yorin Android TV app's code and sends the library, tracker logins and Stremio
/// add-ons to it over the local network, sealed with the code's one-time key (`TVTransferInvite`).
struct SendToTVView: View {
    private enum Step {
        case scan, choose(TVTransferInvite), sending, sent, failed(String)
    }

    @Environment(AppModel.self) private var app
    @State private var step = Step.scan
    @State private var library = true
    @State private var trackers = true
    @State private var addons = true
    @State private var mediaSources = true
    @State private var mangaSources = true

    var body: some View {
        List {
            switch step {
            case .scan:
                scanSection
            case let .choose(invite):
                Section {
                    Toggle("Library & progress", isOn: $library)
                    Toggle("Tracker logins", isOn: $trackers)
                    Toggle("Stremio add-ons", isOn: $addons)
                    Toggle("Anime & video sources", isOn: $mediaSources)
                    Toggle("Manga sources", isOn: $mangaSources)
                } header: {
                    Text("Send to \(invite.host)")
                } footer: {
                    Text(TVTransferSender.footer(app.tracking))
                }
                Section {
                    Button("Send") { send(to: invite) }
                        .disabled(!library && !trackers && !addons && !mediaSources && !mangaSources)
                }
            case .sending:
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Sending…")
                    }
                }
            case .sent:
                Section {
                    Label("Sent. Finish on the TV.", systemImage: "checkmark.circle.fill")
                }
            case let .failed(message):
                Section {
                    Text("Transfer failed: \(message)").foregroundStyle(.red)
                    Button("Scan again") { step = .scan }
                }
            }
        }
        .navigationTitle("Send to TV")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var scanSection: some View {
        Section {
            if DataScannerViewController.isSupported, DataScannerViewController.isAvailable {
                QRScanner { found($0) }
                    .frame(height: 320)
                    .listRowInsets(EdgeInsets())
            }
            Button("Paste the code's link") {
                found(UIPasteboard.general.string ?? "")
            }
        } footer: {
            Text("On the TV: Yorin › Settings › Transfer from phone, then scan its code. Phone and TV must be on "
                + "the same network.")
        }
    }

    private func found(_ text: String) {
        guard case .scan = step else { return }
        if let invite = TVTransferInvite(text) {
            step = .choose(invite)
        } else {
            step = .failed("That isn't a Yorin TV code.")
        }
    }

    private func send(to invite: TVTransferInvite) {
        step = .sending
        Task {
            do {
                let payload = try await TVTransferSender.payload(
                    app: app,
                    library: library,
                    trackers: trackers,
                    addons: addons,
                    mediaSources: mediaSources,
                    mangaSources: mangaSources
                )
                try await TVTransferSender.send(payload, to: invite)
                step = .sent
            } catch {
                step = .failed(error.localizedDescription)
            }
        }
    }
}

/// Builds and posts the payload. Tokens only ever go into the sealed body.
@MainActor
enum TVTransferSender {
    /// Which logins stay behind, for the footer.
    static func footer(_ tracking: TrackingManager) -> String {
        var text = "Your library, progress and categories go as a full backup, merged into the TV's."
        if tracking.malOAuth != nil {
            text += " MyAnimeList's login is tied to this app, so log in to it again on the TV."
        }
        text += " Manga sources come over when an Android extension has the same source; the TV asks to install each."
        return text
    }

    static func payload(
        app: AppModel,
        library: Bool,
        trackers: Bool,
        addons: Bool,
        mediaSources: Bool,
        mangaSources: Bool
    ) async throws -> TVTransferPayload {
        var backup: Data?
        if library {
            let names = Dictionary(app.sources.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("tv-transfer.tachibk")
            defer { try? FileManager.default.removeItem(at: file) }
            try await app.database.writeBackup(
                to: file, sourceNames: names, media: NovelBackupPreferences.options(app: app)
            )
            backup = try Data(contentsOf: file)
        }
        var logins: [TVTransferTracker] = []
        var needsLogin: [String] = []
        if trackers {
            (logins, needsLogin) = trackerLogins(app.tracking)
        }
        var sentAddons: [TVTransferAddon] = []
        if addons {
            let hub = app.media.stremio
            await hub.start()
            sentAddons = hub.addons.filter { !$0.ref.needsSetup }.sorted { $0.ref.position < $1.ref.position }.map {
                TVTransferAddon(
                    url: $0.ref.manifestURL,
                    manifest: $0.manifest.raw,
                    enabled: $0.ref.enabled,
                    animeUse: nil
                )
            }
        }
        var repos: [TVTransferMediaRepo] = []
        var sources: [TVTransferMediaSource] = []
        if mediaSources {
            await app.media.start()
            let manager = app.media.manager
            repos = try await manager.repositories().map {
                TVTransferMediaRepo(url: $0.url, name: $0.name, kind: $0.kind, signingKey: $0.signingKey)
            }
            for installed in await manager.installedSources() {
                let secret = await Set(manager.settingDefinitions(for: installed.id).filter(\.isSecret).map(\.key))
                let settings = await manager.settingValues(for: installed.id).compactMap { key, value in
                    (try? JSONEncoder().encode(value)).map {
                        TVTransferSetting(
                            key: key,
                            value: String(decoding: $0, as: UTF8.self),
                            secret: secret.contains(key)
                        )
                    }
                }
                sources.append(TVTransferMediaSource(
                    sourceId: installed.id,
                    key: installed.entry.scriptID,
                    name: installed.entry.name,
                    repoUrl: installed.entry.repository.absoluteString,
                    settings: settings
                ))
            }
        }
        let manga = mangaSources ? app.sources.map { TVTransferMangaSource(id: $0.id, name: $0.name) } : []
        return TVTransferPayload(
            device: UIDevice.current.name,
            backup: backup,
            trackers: logins,
            addons: sentAddons,
            needsLogin: needsLogin,
            mangaSources: manga,
            mediaSourceRepos: repos,
            mediaSources: sources
        )
    }

    /// AniList, Kitsu, MangaUpdates, Trakt and Simkl logins work on Android as they are (AniList and MangaUpdates
    /// tokens aren't tied to an app; Kitsu, Trakt and Simkl use the same client IDs on both). MyAnimeList's tokens
    /// belong to this app's client ID, which Android can't refresh with, so it's left to log in on the TV.
    static func trackerLogins(_ tracking: TrackingManager) -> ([TVTransferTracker], [String]) {
        var logins: [TVTransferTracker] = []
        var needsLogin: [String] = []
        if let token = tracking.aniListToken, let userID = tracking.aniListUserID {
            logins.append(TVTransferTracker(id: "anilist", accessToken: token, userId: String(userID)))
        }
        if let oauth = tracking.kitsuOAuth, let userID = tracking.kitsuUserID {
            logins.append(TVTransferTracker(
                id: "kitsu",
                accessToken: oauth.accessToken,
                refreshToken: oauth.refreshToken,
                createdAt: oauth.createdAt,
                expiresIn: oauth.expiresIn,
                tokenType: oauth.tokenType,
                userId: userID,
                userName: tracking.kitsuUserName
            ))
        }
        if let session = tracking.mangaUpdatesToken {
            logins.append(TVTransferTracker(
                id: "mangaupdates",
                accessToken: session,
                userName: tracking.mangaUpdatesUserName
            ))
        }
        if tracking.malOAuth != nil {
            needsLogin.append("MyAnimeList")
        }
        let trakt = tracking.tv.trakt
        if let token = trakt.token {
            logins.append(TVTransferTracker(
                id: "trakt",
                accessToken: token.accessToken,
                refreshToken: token.refreshToken,
                expiresAt: token.expiresAt,
                userName: trakt.username,
                redirect: trakt.loginRedirect
            ))
        }
        if let token = tracking.tv.simkl.token {
            logins.append(TVTransferTracker(id: "simkl", accessToken: token, userName: tracking.tv.simkl.username))
        }
        return (logins, needsLogin)
    }

    static func send(_ payload: TVTransferPayload, to invite: TVTransferInvite) async throws {
        guard let url = invite.endpoint else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue(invite.token, forHTTPHeaderField: TVTransferInvite.tokenHeader)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let body = try invite.seal(payload.encoded())
        let (_, response) = try await URLSession.shared.upload(for: request, from: body)
        guard let status = (response as? HTTPURLResponse)?.statusCode, status == 200 else {
            throw TransferError.rejected((response as? HTTPURLResponse)?.statusCode ?? 0)
        }
    }

    enum TransferError: LocalizedError {
        case rejected(Int)

        var errorDescription: String? {
            switch self {
            case let .rejected(status): "The TV refused the transfer (\(status)). Open a new code on the TV."
            }
        }
    }
}

/// VisionKit's live QR scanner (Send to TV, and approving a Yorin account sign-in).
struct QRScanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_: DataScannerViewController, context _: Context) {}

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator _: Coordinator) {
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onCode: onCode)
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void

        init(onCode: @escaping (String) -> Void) {
            self.onCode = onCode
        }

        func dataScanner(_: DataScannerViewController, didAdd items: [RecognizedItem], allItems _: [RecognizedItem]) {
            for case let .barcode(barcode) in items {
                if let text = barcode.payloadStringValue {
                    onCode(text)
                    return
                }
            }
        }
    }
}
