import MediaCore
#if DEBUG
    import Foundation
    import SourceRuntime

    extension AppModel {
        /// `-cloudstream-check <repository link> [names]`: CloudStream on this iPhone end to end, for a run on a phone
        /// or the Simulator: the beta on, the runtime, the engine started and paired ("This iPhone"), the repository
        /// added, the named extensions (comma-separated; default the first three) installed, then each add-on's
        /// first catalog, first title and its streams. The report goes to Documents/cloudstream-check.txt.
        func runCloudStreamCheck(_ arguments: [String]) async {
            guard let index = arguments.firstIndex(of: "-cloudstream-check"),
                  index + 1 < arguments.count else { return }
            let repo = arguments[index + 1]
            let names = index + 2 < arguments.count && !arguments[index + 2].hasPrefix("-")
                ? arguments[index + 2].split(separator: ",").map(String.init) : []
            let clock = ContinuousClock()
            let began = clock.now
            var lines: [String] = []
            func note(_ line: String) {
                let seconds = Double((clock.now - began).components.seconds)
                lines.append(String(format: "[%5.1fs] ", seconds) + line)
                let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                try? (lines.joined(separator: "\n") + "\n")
                    .write(
                        to: documents.appendingPathComponent("cloudstream-check.txt"),
                        atomically: true,
                        encoding: .utf8
                    )
            }
            await localExtensions.setEnabled(true)
            for _ in 0 ..< 600 where localExtensions.runtimeFiles == nil {
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard localExtensions.runtimeFiles != nil else { return note("No runtime (download failed?)") }
            note("Runtime ready")
            guard let record = await yorinServer.connectOnThisIPhone() else {
                return note(
                    "FAILED: the engine did not start: \(localExtensions.cloudStreamError ?? "\(localExtensions.runtime)")"
                )
            }
            note("Engine started, paired as \(record.name), engines \(record.engines.joined(separator: ","))")
            do {
                try await yorinServer.addRepo(record, url: repo)
                let repos = try await yorinServer.repos(record)
                guard let added = repos.first(where: { $0.url == repo }) ?? repos.first else {
                    return note("FAILED: no repository after adding")
                }
                note("Repository \(added.name): \(added.extensions.count) extensions")
                let wanted = names.isEmpty ? Array(added.extensions.prefix(3))
                    : added.extensions.filter { names.contains($0.internalName) }
                for ext in wanted {
                    let t = clock.now
                    do {
                        try await yorinServer.install(record, repoUrl: added.url, extension: ext)
                        note("Installed \(ext.name) in \(clock.now - t)")
                    } catch {
                        note("FAILED install \(ext.name): \(error.localizedDescription)")
                    }
                }
                guard let urls = yorinServer.urls(record) else { return note("FAILED: no token") }
                for ext in wanted {
                    await checkAddon(urls.manifestUrl(ext.internalName), name: ext.name, note: note)
                }
            } catch {
                note("FAILED: \(error.localizedDescription)")
            }
            note("Done")
        }

        private func checkAddon(_ manifestURL: String, name: String, note: (String) -> Void) async {
            func get(_ url: String) async -> [String: Any]? {
                guard let address = URL(string: url),
                      let (data, _) = try? await URLSession.shared.data(from: address) else { return nil }
                return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            }
            let base = manifestURL.replacingOccurrences(of: "/manifest.json", with: "")
            guard let manifest = await get(manifestURL),
                  let catalog = (manifest["catalogs"] as? [[String: Any]])?.first,
                  let type = catalog["type"] as? String, let id = catalog["id"] as? String else {
                return note("\(name): no manifest or catalog")
            }
            let metas = await get("\(base)/catalog/\(type)/\(id).json")?["metas"] as? [[String: Any]] ?? []
            note("\(name): catalog \(id) \(metas.count) titles")
            guard let first = metas.first, let metaID = first["id"] as? String,
                  let metaType = first["type"] as? String else { return }
            let encoded = metaID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? metaID
            let meta = await get("\(base)/meta/\(metaType)/\(encoded).json")?["meta"] as? [String: Any]
            let videos = meta?["videos"] as? [[String: Any]] ?? []
            note("\(name): \(meta?["name"] as? String ?? "?"), \(videos.count) videos")
            let videoID = (videos.first?["id"] as? String) ?? metaID
            let video = videoID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? videoID
            let streams = await get("\(base)/stream/\(metaType)/\(video).json")?["streams"] as? [[String: Any]] ?? []
            note("\(name): \(streams.count) streams")
            // The show page's own path: which installed add-ons it asks, and what it gets.
            let hub = media.stremio
            await hub.reload()
            for ref in hub.refs {
                // Only the host: add-on links can hold the user's keys.
                let host = URL(string: ref.manifestURL)?.host ?? "?"
                let prefixes = ref.manifest.idPrefixes(for: "meta") ?? []
                note("  add-on \(ref.name) on \(host) usable \(ref.isUsable) meta \(ref.manifest.serves(resource: "meta")) prefixes \(prefixes)")
            }
            let asked = StremioSelection.answering(hub.refs, resource: "meta", type: metaType, id: metaID)
            note("\(name): the page asks \(asked.map(\.name)) for \(metaType)/\(metaID.prefix(40))")
            let answer = await hub.metaAnswer(type: metaType, id: metaID)
            note("\(name): the page gets \(answer?.meta.name ?? "nothing")")
        }
    }
#endif
