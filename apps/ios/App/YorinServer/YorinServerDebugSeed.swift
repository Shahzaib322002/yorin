#if DEBUG
    import Foundation
    import SourceRuntime

    /// For the simulator and screenshots (debug builds only): `-uitest-yorin-server <page>` adds a Yorin server named
    /// "Studio Mac" at `http://192.168.1.20:4610` (demo content, nothing is asked of it), then opens a page:
    /// - `connect-live` / `page-live`: no seed; the Connect screen, or the first real connection's page;
    /// - `connect`: Sources › Connect a Yorin server;
    /// - `server`: the connected server's page;
    /// - `paused`: the same page with the server not answering (Paused);
    /// - `sources`: Settings › Sources › Manga with the server listed.
    @MainActor
    enum YorinServerDebugSeed {
        static let argument = "-uitest-yorin-server"
        static let base = "http://192.168.1.20:4610"

        static var sampleRepos: [YorinServerRepo] {
            let names = [
                "Example One", "Example Two", "Example Three", "Example Four", "Example Five", "Example Six",
            ]
            let installed = names.map {
                YorinServerExtension(
                    internalName: $0, name: $0, version: "3", installedVersion: "3", error: nil
                )
            }
            let more = (7 ... 12).map {
                YorinServerExtension(
                    internalName: "Example\($0)", name: "Example \($0)", version: "1", installedVersion: nil, error: nil
                )
            }
            return [YorinServerRepo(
                url: "https://example.org/streams/repo.json", name: "Example Streams", extensions: installed + more
            )]
        }

        static var sampleMihonRepos: [MihonRepoInfo] {
            [MihonRepoInfo(url: "https://example.org/manga/index.min.json", name: "Example Manga Repo", count: 120)]
        }

        /// `live`: connects to the server named by `-yorin-server-link`, then runs `-yorin-server-steps` (comma
        /// separated `mihon-repo:<url>`, `mihon-install:<pkg>`, `cs-repo:<url>`, `cs-install:<name>`) through the same
        /// code the screens use, writes what happened to `Documents/yorin-server-steps.log`, and opens the server
        /// page (or `-yorin-server-open source`, the first Mihon source's listing).
        private static func runLive(app: AppModel, arguments: [String]) async {
            func value(_ name: String) -> String? {
                arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
            }
            var log = ""
            func note(_ text: String) {
                log += text + "\n"
                let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("yorin-server-steps.log")
                try? log.write(to: url, atomically: true, encoding: .utf8)
            }
            guard let link = value("-yorin-server-link"),
                  case let .success(pairing) = YorinServerHub.pairing(address: link, key: "") else {
                note("no link")
                return
            }
            var record: YorinServerRecord?
            do {
                record = try await app.yorinServer.connect(
                    baseUrl: pairing.baseUrl, token: pairing.token, remoteID: pairing.remoteID
                )
                note("connected \(record?.engines.joined(separator: ",") ?? "")")
            } catch {
                note("connect failed: \(error.localizedDescription)")
            }
            for step in (value("-yorin-server-steps") ?? "").split(separator: ",").map(String.init) {
                let parts = step.split(separator: ":", maxSplits: 1).map(String.init)
                guard parts.count == 2, let current = app.yorinServer.servers.first else { continue }
                do {
                    switch parts[0] {
                    case "mihon-repo", "cs-repo":
                        guard let offer = await app.yorinServer.offer(for: parts[1]) else {
                            note("\(step): no offer")
                            continue
                        }
                        try await app.yorinServer.add(offer)
                        note("\(step): added as \(offer.kind.rawValue)")
                    case "mihon-list":
                        guard let id = current.suwayomiServerID, let managed = app.suwayomi.server(id) else { continue }
                        let list = try await app.suwayomi.client(managed).extensions(refresh: true)
                        note("\(step): " + list.map { "\($0.pkgName) installed=\($0.isInstalled)" }
                            .joined(separator: "; "))
                    case "mihon-install":
                        guard let id = current.suwayomiServerID, let managed = app.suwayomi.server(id) else {
                            note("\(step): no suwayomi record")
                            continue
                        }
                        try await app.suwayomi.client(managed).setExtension(parts[1], .install)
                        try await app.suwayomi.refreshSources(id)
                        note("\(step): installed, \(app.suwayomi.server(id)?.sources.count ?? 0) sources")
                    case "cs-install":
                        let repos = try await app.yorinServer.repos(current)
                        guard let found = repos
                            .first(where: { $0.extensions.contains { $0.internalName == parts[1] } }),
                            let ext = found.extensions.first(where: { $0.internalName == parts[1] }) else {
                            note("\(step): not offered")
                            continue
                        }
                        try await app.yorinServer.install(current, repoUrl: found.url, extension: ext)
                        note("\(step): installed, \(app.yorinServer.servers.first?.addons.count ?? 0) add-ons")
                    default:
                        note("\(step): unknown")
                    }
                } catch {
                    note("\(step): \(error.localizedDescription)")
                }
            }
            try? await Task.sleep(for: .milliseconds(800))
            MediaTabSwitch.request(.browse)
            try? await Task.sleep(for: .milliseconds(400))
            guard let current = app.yorinServer.servers.first else { return }
            if value("-yorin-server-open") == "source",
               let source = app.sources.compactMap({ $0 as? SuwayomiSource }).first {
                MediaTabSwitch.shared.requestedRoute = .source(id: source.id, listing: .popular)
            } else if value("-yorin-server-open") == "addons" {
                MediaTabSwitch.shared.requestedRoute = .yorinServer(id: current.serverID)
            } else {
                MediaTabSwitch.shared.requestedRoute = .yorinServer(id: current.serverID)
            }
        }

        static func runIfRequested(app: AppModel) async {
            let arguments = ProcessInfo.processInfo.arguments
            guard let index = arguments.firstIndex(of: argument) else { return }
            let page = arguments.indices.contains(index + 1) ? arguments[index + 1] : "server"
            if page == "live" {
                await runLive(app: app, arguments: arguments)
                return
            }
            if page == "connect-live" || page == "page-live" {
                // Nothing seeded: the real server paired with `-yorin-server-link` (or already connected).
                try? await Task.sleep(for: .milliseconds(800))
                MediaTabSwitch.request(.browse)
                try? await Task.sleep(for: .milliseconds(400))
                MediaTabSwitch.shared.requestedRoute = page == "connect-live"
                    ? .yorinServerConnect : app.yorinServer.servers.first.map { .yorinServer(id: $0.serverID) }
                return
            }
            let serverID = YorinServerRules.serverID(base)
            let urls = YorinServerRules.Urls(baseUrl: base, token: String(repeating: "x", count: 43))
            let sources = [
                ("2499283573021220255", "MangaDex", "en"), ("1998944621602463790", "Comick", "en"),
                ("6400665728063187402", "Rawkuma", "ja"),
            ].map {
                SuwayomiSourceInfo(
                    id: $0.0, name: $0.1, lang: $0.2, displayName: "\($0.1) (\($0.2.uppercased()))", iconURL: nil,
                    isNSFW: false, supportsLatest: true
                )
            }
            await app.suwayomi.debugAppend(SuwayomiServerRecord(
                serverID: urls.suwayomiServerID, name: "Studio Mac", url: "\(base)/suwayomi", userName: "", addedAt: 0,
                sources: sources, managedBy: serverID
            ))
            var addons: [String: String] = [:]
            for name in ["One", "Two", "Three", "Four", "Five", "Six"] {
                addons[urls.addonKey("Example\(name)")] = "debug"
            }
            app.yorinServer.debugSeed(YorinServerRecord(
                serverID: serverID, remoteID: "6f1c2d3e-0000-4000-8000-00000000a001", name: "Studio Mac", url: base,
                addedAt: 0, version: "1.0.0", state: page == "paused" ? "unreachable" : "connected",
                engines: ["mihon", "suwayomi", "cloudstream"], cloudStreamExtensions: 6,
                engineText: ["suwayomi": "Suwayomi v2.4", "cloudstream": "6 extensions"], addons: addons,
                suwayomiServerID: urls.suwayomiServerID
            ))
            try? await Task.sleep(for: .milliseconds(800))
            MediaTabSwitch.request(.browse)
            try? await Task.sleep(for: .milliseconds(400))
            switch page {
            case "connect": MediaTabSwitch.shared.requestedRoute = .yorinServerConnect
            case "sources": MediaTabSwitch.shared.requestedRoute = .mangaSources
            default: MediaTabSwitch.shared.requestedRoute = .yorinServer(id: serverID)
            }
        }
    }
#endif
