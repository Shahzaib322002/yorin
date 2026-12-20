import MediaCore
#if DEBUG
    import Foundation

    extension AppModel {
        /// `-addons-check`: every installed add-on that serves titles opens its first catalog title the way the show
        /// page does (`StremioHub.metaAnswer`), and the add-on's own answer is shown with any error. For a run on a
        /// phone; the report goes to Documents/addons-check.txt. Only add-on names and hosts are written: links can
        /// hold the user's keys.
        func runAddonsCheck() async {
            var lines: [String] = []
            func note(_ line: String) {
                lines.append(line)
                let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                try? (lines.joined(separator: "\n") + "\n")
                    .write(to: documents.appendingPathComponent("addons-check.txt"), atomically: true, encoding: .utf8)
            }
            note("Waiting 40 s for the engines to start")
            try? await Task.sleep(for: .seconds(40))
            for server in yorinServer.servers {
                await yorinServer.refresh(server.serverID)
                let now = yorinServer.server(server.serverID)
                note("Server \(server.name): \(String(describing: now?.parsedState))")
            }
            let hub = media.stremio
            await hub.reload()
            for ref in hub.refs where ref.isUsable && ref.manifest.serves(resource: "meta") {
                let host = URL(string: ref.manifestURL)?.host ?? "?"
                guard let catalog = ref.manifest.catalogs.first(where: \.isDiscoverable) else {
                    note("\(ref.name) (\(host)): no catalog to try")
                    continue
                }
                let items: [StremioMetaPreview]
                do {
                    items = try await hub.client.catalog(manifestURL: ref.manifestURL, catalog: catalog)
                } catch {
                    note("\(ref.name) (\(host)): catalog FAILED: \(error)")
                    continue
                }
                guard let first = items.first else {
                    note("\(ref.name) (\(host)): catalog empty")
                    continue
                }
                let asked = StremioSelection.answering(hub.refs, resource: "meta", type: first.type, id: first.id)
                var direct = "?"
                do {
                    let meta = try await hub.client.meta(manifestURL: ref.manifestURL, type: first.type, id: first.id)
                    direct = meta.map { "\($0.name), \($0.videos.count) videos" } ?? "no meta"
                } catch {
                    direct = "FAILED: \(error)"
                    // The engine on this iPhone says why in the body; other add-ons' links can hold keys, so only it.
                    if host == "127.0.0.1",
                       let url = URL(string: StremioRoutes.meta(
                           manifestURL: ref.manifestURL,
                           type: first.type,
                           id: first.id
                       )),
                       let (data, response) = try? await URLSession.shared.data(from: url) {
                        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                        direct += " [\(status)] " + String(decoding: data.prefix(400), as: UTF8.self)
                    }
                }
                let page = await hub.metaAnswer(type: first.type, id: first.id)
                note("\(ref.name) (\(host)): \(first.type)/\(first.id.prefix(50)) asks \(asked.map(\.name)); "
                    + "add-on says \(direct); the page gets \(page?.meta.name ?? "NOTHING")")
            }
            note("Done")
        }
    }
#endif
