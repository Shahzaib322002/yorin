import Darwin
import Foundation
import MangaCore
import MediaCore
import os
import SourceRuntime

/// The beta's measurements (docs/ios-on-device-extensions.md, "Size and speed"): starts the runtime, installs a
/// repository's first supported extension, lists its popular titles and notes the times and the app's memory.
/// Settings › Sources › Manga › Measure (debug builds), or at launch with `-local-extensions-demo <repository link>`.
extension LocalExtensionsHub {
    struct CheckReport: Equatable {
        var lines: [String]
    }

    func runCheck(repositoryLink: String? = nil) async -> CheckReport {
        var lines: [String] = []
        let clock = ContinuousClock()
        func ms(_ d: Duration) -> String {
            LocalExtensionsSection
                .seconds(Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15)
        }
        lines.append("Memory before: \(Self.footprintMB()) MB")
        let started = clock.now
        await start()
        if case let .failed(reason) = runtime {
            return CheckReport(lines: lines + ["Start failed: \(reason)"])
        }
        if case .needsRuntime = runtime {
            return CheckReport(lines: lines + ["The runtime isn't on this iPhone: \(download.state)"])
        }
        let times = jvm.startTimes
        lines.append("Cold start \(ms(clock.now - started))"
            + (times.map { " (VM \(Int($0.vmMilliseconds)) ms, host \(Int($0.hostMilliseconds)) ms)" } ?? ""))
        do {
            var repo = repositories.first
            if let repositoryLink {
                let t = clock.now
                repo = try await addRepository(repositoryLink)
                lines.append("Repository \(ms(clock.now - t)): \(repo?.extensions.count ?? 0) extensions")
            }
            guard let repo else { return CheckReport(lines: lines + ["No repository added"]) }
            // `-local-extensions-pkgs a,b,c` (with `-local-extensions-demo <repo>`): install each from the repository
            // and
            // load its popular list, one line per extension (testing many real extensions in one run).
            if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "-local-extensions-pkgs"),
               index + 1 < ProcessInfo.processInfo.arguments.count {
                let packages = ProcessInfo.processInfo.arguments[index + 1].split(separator: ",").map(String.init)
                for pkg in packages {
                    await lines.append(checkPackage(pkg, in: repo, clock: clock, ms: ms))
                }
                lines.append("Memory after: \(Self.footprintMB()) MB")
                return finish(lines)
            }
            guard let ext = repo.extensions.first(where: { $0.isSupportedLib }) else {
                return CheckReport(lines: lines + ["No supported extension in \(repo.name)"])
            }
            if installedRecord(ext.pkg) == nil {
                let t = clock.now
                try await install(ext, from: repo)
                lines.append("Install \(ext.displayName) \(ms(clock.now - t)) (signature check + dex2jar)")
            }
            if ext.isAnime {
                publishAnime()
                lines += await animeCheck(pkg: ext.pkg, clock: clock, ms: ms)
                lines.append("Memory after: \(Self.footprintMB()) MB")
                return finish(lines)
            }
            guard let info = installedRecord(ext.pkg)?.info.sources.first else {
                return CheckReport(lines: lines + ["Installed, but no source"])
            }
            let source = LocalExtensionSource(info: info, host: jvm)
            var t = clock.now
            let page = try await source.popular(page: 1)
            lines.append("First popular \(ms(clock.now - t)): \(page.mangas.count) titles")
            t = clock.now
            _ = try await source.popular(page: 2)
            lines.append("Next popular \(ms(clock.now - t))")
            if let manga = page.mangas.first {
                t = clock.now
                let chapters = try await source.chapters(manga)
                lines.append("Chapters \(ms(clock.now - t)): \(chapters.count)")
            }
        } catch {
            lines.append("Failed: \(error.localizedDescription)")
        }
        lines.append("Memory after: \(Self.footprintMB()) MB")
        return finish(lines)
    }

    /// An Aniyomi extension through the add-on pipeline, as Anime browse, details and the player ask it: the first
    /// catalog, the first title's meta, its first episode's streams (with the headers the player gets).
    private func animeCheck(pkg: String, clock: ContinuousClock, ms: (Duration) -> String) async -> [String] {
        guard let addons = LocalAniyomiBridge.shared.addons,
              let ref = LocalAniyomiBridge.shared.addonRefs(after: 0).first(where: { $0.manifestURL.contains(pkg) }),
              let catalog = ref.manifest.catalogs.first else { return ["No add-on for \(pkg)"] }
        var lines: [String] = []
        let base = StremioRoutes.transportBase(manifestURL: ref.manifestURL)
        func get(_ url: String) async -> [String: Any] {
            let reply = await addons.handle(url)
            return (try? JSONSerialization.jsonObject(with: reply.body) as? [String: Any]) ?? ["status": reply.status]
        }
        var t = clock.now
        let metas = await get(StremioRoutes.catalog(
            manifestURL: base,
            catalog: catalog
        ))["metas"] as? [[String: Any]] ??
            []
        lines.append("Anime catalog \(catalog.id) \(ms(clock.now - t)): \(metas.count) titles")
        guard let id = metas.first?["id"] as? String else { return lines }
        t = clock.now
        let meta = await get(StremioRoutes.meta(manifestURL: base, type: "series", id: id))["meta"] as? [String: Any]
        let videos = meta?["videos"] as? [[String: Any]] ?? []
        lines.append("Meta \(ms(clock.now - t)): \(meta?["name"] as? String ?? "?"), \(videos.count) episodes")
        guard let episode = videos.first?["id"] as? String else { return lines }
        t = clock.now
        let streams = await get(StremioRoutes.stream(manifestURL: base, type: "series", videoId: episode))["streams"]
            as? [[String: Any]] ?? []
        let headers =
            ((streams.first?["behaviorHints"] as? [String: Any])?["proxyHeaders"] as? [String: Any])?["request"]
                as? [String: String] ?? [:]
        lines
            .append(
                "Streams \(ms(clock.now - t)): \(streams.count), headers \(headers.keys.sorted().joined(separator: ", "))"
            )
        return lines
    }

    private func checkPackage(
        _ pkg: String,
        in repo: LocalRepositoryRecord,
        clock: ContinuousClock,
        ms: (Duration) -> String
    ) async -> String {
        guard let ext = repo.extensions.first(where: { $0.pkg == pkg }) else { return "\(pkg): not in \(repo.name)" }
        do {
            var note = ""
            if installedRecord(ext.pkg) == nil {
                let t = clock.now
                try await install(ext, from: repo)
                note = "installed \(ms(clock.now - t)), "
            }
            guard let info = installedRecord(ext.pkg)?.info.sources.first
            else { return "\(ext.displayName): no source" }
            let t = clock.now
            let page = try await LocalExtensionSource(info: info, host: jvm).popular(page: 1)
            return "\(ext.displayName): \(note)popular \(ms(clock.now - t)), \(page.mangas.count) titles"
        } catch {
            return "\(ext.displayName): FAILED \(String(error.localizedDescription.prefix(200)))"
        }
    }

    private func finish(_ lines: [String]) -> CheckReport {
        let report = CheckReport(lines: lines)
        // Also in Documents (shown in the Files app), so a run on a phone can be read without a debugger.
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? (lines.joined(separator: "\n") + "\n").write(
            to: documents.appendingPathComponent("local-extensions-check.txt"), atomically: true, encoding: .utf8
        )
        Logger(subsystem: "Tachiyomi", category: "local-extensions")
            .notice("Check: \(lines.joined(separator: " | "), privacy: .public)")
        return report
    }

    /// The app's physical footprint (what iOS counts against its memory limit).
    nonisolated static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : -1
    }
}
