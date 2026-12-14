#if DEBUG
    import Foundation
    import MangaData
    import YorinAccount

    /// For the simulator and screenshots (debug builds only): `-uitest-setup <account|sheet>` signs in a fake
    /// account (no network), fills the setup mirror with sample rows (14 of 17 set up, two need you, one failed,
    /// seven not on this device) and opens Settings › Account (`account`) or the sheet (`sheet`).
    @MainActor
    enum SetupDebugSeed {
        static let argument = "-uitest-setup"

        static func runIfRequested(app: AppModel) async {
            let arguments = ProcessInfo.processInfo.arguments
            guard let index = arguments.firstIndex(of: argument) else { return }
            let page = arguments.indices.contains(index + 1) ? arguments[index + 1] : "account"
            // The account's launch chore (3 s) reads the Keychain and would sign the fake session out again.
            try? await Task.sleep(for: .seconds(5))
            app.account.debugSignIn()
            Task {
                // The account's own start-up may sign the fake session out again; hold it for a while.
                for _ in 0 ..< 30 {
                    try? await Task.sleep(for: .seconds(1))
                    if !app.account.isSignedIn {
                        app.account.debugSignIn()
                    }
                }
            }
            await app.setup.mirror.debugFill(sample())
            await app.setup.refresh()
            try? await Task.sleep(for: .milliseconds(600))
            if page == "sheet" {
                app.setup.status.openSheet()
            } else {
                MediaTabSwitch.request(.browse)
                try? await Task.sleep(for: .milliseconds(400))
                MediaTabSwitch.shared.requestedRoute = .accountSettings
            }
        }

        private static func entry(
            _ key: String,
            _ status: SetupStatus,
            reason: String? = nil,
            name: String
        ) -> SetupMirrorEntry {
            var entry = SetupMirrorEntry(row: SetupRow(
                key: key,
                data: [
                    "name": .string(name), "repo_url": .string("https://example.org/repo"),
                    "transport_url": .string(key.components(separatedBy: "addon:stremio:").last ?? ""),
                    "url": .string("https://books.example.org/private"),
                    "needs_secret": .bool(key.contains("stremio-secret")),
                ],
                updatedAt: 1_700_000_000_000
            ))
            entry.status = status
            entry.reason = reason
            entry.appliedAt = entry.row.updatedAt
            return entry
        }

        static func sample() -> [SetupMirrorEntry] {
            var rows: [SetupMirrorEntry] = []
            for index in 0 ..< 3 {
                rows.append(entry("repo:yorin-js:https://example.org/r\(index)", .done, name: "Repo \(index + 1)"))
            }
            for index in 0 ..< 8 {
                rows.append(entry("ext:yorin-js:en.source\(index)", .done, name: "Source \(index + 1)"))
            }
            for index in 0 ..< 2 {
                rows.append(entry("plugin:lnreader:novel\(index)", .done, name: "Novel plugin \(index + 1)"))
            }
            rows.append(entry("addon:stremio:https://addon.example.org/manifest.json", .done, name: "Example add-on"))
            rows.append(entry(
                "addon:stremio:stremio-secret://secret.example.org/0123456789abcdef",
                .needsUser,
                reason: "secret",
                name: "Example private add-on"
            ))
            rows.append(entry(
                "server:opds:https://books.example.org/private|reader",
                .needsUser,
                reason: "sign_in",
                name: "Home book server"
            ))
            rows.append(entry(
                "ext:yorin-js:en.scans",
                .failed,
                reason: "Download didn't match its checksum",
                name: "Example Scans"
            ))
            for index in 0 ..< 6 {
                rows.append(entry(
                    "ext:mihon-apk:eu.example.ext\(index)",
                    .unavailable,
                    reason: "platform",
                    name: "Android extension \(index + 1)"
                ))
            }
            rows.append(entry(
                "server:jellyfin:http://media.example.org:8096|alice",
                .unavailable,
                reason: "unknown",
                name: "Home"
            ))
            return rows
        }
    }
#endif
