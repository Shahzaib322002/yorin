#if DEBUG
    import Foundation
    import MangaData
    import MediaCore
    import MediaRuntime

    /// Made-up sources for screenshots (`-tvSourcesSeed`): a few installed sources (one needing a phone, one off), a
    /// repository with entries, and an add-on or repository preview for `-tvAddCheck`. No real sites or repositories.
    extension TVSeed {
        static var sourcesSeeded: Bool {
            enabled && arguments.contains("-tvSourcesSeed")
        }

        static let fakeSources: [TVMedia.Source] = [
            TVMedia.Source(id: 9001, name: "Lantern Streams", lang: "en", types: ["anime"], needsPhone: false),
            TVMedia.Source(id: 9002, name: "Harbor Cinema", lang: "en", types: ["movie", "tv"], needsPhone: true),
            TVMedia.Source(
                id: 9003,
                name: "Orchard Player",
                lang: "multi",
                types: ["anime", "movie", "tv"],
                needsPhone: false,
                disabled: true
            ),
        ]

        static let repoRecord = MediaSourceRepoRecord(
            url: "https://repo.example.invalid/index.json",
            name: "Example Repository",
            kind: "shiori"
        )

        static var repoEntries: [MediaRepoEntry]? {
            guard sourcesSeeded else { return nil }
            let rows = [
                ("Lantern Streams", "en", ["anime"], "1.4.0", 9001),
                ("Meadow Movies", "en", ["movie"], "0.9.2", 9010),
                ("Orchard Player", "multi", ["anime", "movie", "tv"], "2.0.1", 9003),
                ("Pine Series", "es", ["tv"], "1.1.0", 9011),
            ]
            return rows.compactMap { name, lang, types, version, number -> MediaRepoEntry? in
                let json: [String: Any] = [
                    "repository": "https://repo.example.invalid/index.json", "format": "shiori",
                    "scriptID": "seed\(number)", "name": name, "lang": lang, "types": types, "version": version,
                    "versionCode": number, "scriptURL": "https://repo.example.invalid/\(number).js", "nsfw": false,
                    "mediaApi": 1, "hasSettings": false,
                ]
                guard let data = try? JSONSerialization.data(withJSONObject: json) else { return nil }
                return try? JSONDecoder().decode(MediaRepoEntry.self, from: data)
            }
        }

        static func addPreview(_ kind: TVAddKind) -> TVAddSourceView.Phase {
            if kind == .repo {
                return .repo(name: "Example Repository", count: 4)
            }
            if let manifest = StremioManifestSeed.sample {
                return .addon(TVSourcesModel.AddonPreview(
                    url: "https://addon.example.invalid/manifest.json",
                    manifest: manifest,
                    replaces: false
                ))
            }
            return .failed("No sample")
        }
    }

    enum StremioManifestSeed {
        static var sample: StremioManifest? {
            StremioManifest.parse("""
            {"id":"example.addon","version":"1.2.0","name":"Example Add-on","description":"Made up",\
            "types":["movie","series"],"resources":["catalog","meta","stream"],\
            "catalogs":[{"type":"movie","id":"top","name":"Top"}]}
            """)
        }
    }

    // MARK: Servers

    extension TVSeed {
        static var serversSeeded: Bool {
            enabled && arguments.contains("-tvServersSeed")
        }

        static let serverRecord = JellyfinServerRecord(
            sourceID: 777, kind: .jellyfin, serverID: "seed", name: "Living Room Server",
            url: "http://192.168.1.20:8096", userID: "u", userName: "viewer", addedAt: 0
        )

        static func serverShelves() -> [TVServerModel.Shelf] {
            func items(_ titles: [(String, String)], still: Bool = false) -> [TVItem] {
                titles.map { name, caption in
                    TVItem(
                        origin: .library(0), title: name, poster: TVSeedArt.url(.poster, name),
                        still: TVSeedArt.url(.still, name), caption: caption, idOverride: "srv:\(name)"
                    )
                }
            }
            return [
                TVServerModel.Shelf(id: "resume", title: "Continue watching", items: items([
                    ("Moonlit Harbor", "S1 E4"), ("Paper Lanterns", "S2 E1"), ("The Long Orchard", "1 h 12 min left"),
                ])),
                TVServerModel.Shelf(id: "latest.movies", title: "Latest in Movies", items: items([
                    ("Winter Signal", "2024"), ("Glass Tide", "2023"), ("Quiet Machines", "2022"),
                    ("A Field of Ash", "2021"), ("North of Nowhere", "2020"),
                ])),
                TVServerModel.Shelf(id: "latest.shows", title: "Latest in Shows", items: items([
                    ("Harbor Lights", "2024"), ("Slow Rivers", "2023"), ("Fifth Floor", "2022"),
                ])),
            ]
        }
    }
#endif
