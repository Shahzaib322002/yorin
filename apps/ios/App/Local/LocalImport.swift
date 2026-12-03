import Foundation

/// Importing comics from Files (or "Open in" from another app) into the local source's folder:
/// whole series folders keep their name; loose archives, chapter folders and images go into
/// one series the user names. Mirrors how J2K's local source lays series out on disk.
enum LocalImport {
    enum Kind: Equatable {
        /// A .cbz or .zip: one chapter.
        case archive
        /// A folder of images: one chapter.
        case chapterFolder
        /// A folder holding chapters (archives or image folders): a whole series.
        case seriesFolder
        /// A single image; loose images become one chapter together.
        case image
    }

    struct Item: Equatable, Identifiable {
        let url: URL
        let kind: Kind

        var id: URL {
            url
        }

        var name: String {
            url.lastPathComponent
        }
    }

    struct Plan: Equatable {
        /// Series folders, each imported under its own name.
        var seriesFolders: [Item] = []
        /// Chapters and images grouped into the one series the user names.
        var loose: [Item] = []
        /// What cannot be imported (other file types, empty folders).
        var unsupported: [URL] = []
        /// The name offered for the loose items' series.
        var suggestedName = ""

        var needsName: Bool {
            !loose.isEmpty
        }

        var isEmpty: Bool {
            seriesFolders.isEmpty && loose.isEmpty
        }

        /// Copy steps, for progress: one per item.
        var stepCount: Int {
            seriesFolders.count + loose.count
        }
    }

    struct Failure: Equatable, Identifiable {
        let name: String
        let message: String

        var id: String {
            name + message
        }
    }

    struct Outcome: Equatable {
        /// Series folders written to, by folder name, in import order.
        var series: [String] = []
        var imported = 0
        var failures: [Failure] = []
    }

    // MARK: Planning

    /// What a picked URL is, or nil when it can't be imported.
    static func classify(_ url: URL) -> Kind? {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return nil }
        guard isDirectory.boolValue else {
            let ext = url.pathExtension.lowercased()
            if LocalSource.archiveExtensions.contains(ext) {
                return .archive
            }
            return LocalSource.imageExtensions.contains(ext) ? .image : nil
        }
        let children = visibleChildren(of: url)
        if children.contains(where: isChapter) {
            return .seriesFolder
        }
        return children.contains { LocalSource.imageExtensions.contains($0.pathExtension.lowercased()) }
            ? .chapterFolder : nil
    }

    /// Sorts the picked URLs into series folders, loose chapters and what is skipped.
    static func plan(for urls: [URL]) -> Plan {
        var plan = Plan()
        for url in urls {
            withAccess(url) {
                switch classify(url) {
                case .seriesFolder: plan.seriesFolders.append(Item(url: url, kind: .seriesFolder))
                case let kind?: plan.loose.append(Item(url: url, kind: kind))
                case nil: plan.unsupported.append(url)
                }
            }
        }
        plan.loose.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        plan.suggestedName = suggestedName(for: plan.loose.map(\.url))
        return plan
    }

    /// A series name from file names: chapter and volume numbers, scanlator tags and the
    /// extension dropped; for several files, what their names share. Loose images are named
    /// after their folder.
    static func suggestedName(for urls: [URL]) -> String {
        guard let first = urls.first else { return "" }
        if urls.allSatisfy({ LocalSource.imageExtensions.contains($0.pathExtension.lowercased()) }) {
            return cleanTitle(first.deletingLastPathComponent().lastPathComponent)
        }
        let names = urls.map { cleanTitle($0.deletingPathExtension().lastPathComponent) }
        if Set(names).count == 1 {
            return names[0]
        }
        let shared = names.dropFirst().reduce(names[0]) { prefix, name in
            String(zip(prefix, name).prefix { $0 == $1 }.map(\.0))
        }
        let trimmed = trimSeparators(shared.replacingOccurrences(
            of: #"\d+$"#,
            with: "",
            options: .regularExpression
        ))
        return trimmed.count >= 2 ? trimmed : names[0]
    }

    /// "[Group] Berserk v01 c003 (2019)" → "Berserk".
    static func cleanTitle(_ raw: String) -> String {
        var name = raw.replacingOccurrences(of: "_", with: " ")
        for pattern in [#"\[[^\]]*\]"#, #"\([^)]*\)"#, #"\{[^}]*\}"#] {
            name = name.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        // Trailing "Vol. 1", "v01", "Chapter 12", "ch.3", "c001" or "#5", repeatedly; a bare
        // trailing number only when there was no such marker ("Mob Psycho 100 v01" keeps 100).
        let marker = #"(?i)[\s\-–.,]*(?:\b(?:vol(?:ume)?|v|ch(?:apter)?|c|ep(?:isode)?)\.?\s*|#\s*)"#
            + #"\d+(?:\.\d+)?[a-z]?\s*$"#
        let bare = #"[\s\-–.,]*\s\d+(?:\.\d+)?\s*$"#
        var stripped = false
        while let shorter = strip(marker, from: name) {
            name = shorter
            stripped = true
        }
        if !stripped, let shorter = strip(bare, from: name) {
            name = shorter
        }
        let collapsed = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let result = trimSeparators(collapsed)
        return result.isEmpty ? trimSeparators(raw) : result
    }

    /// A name that is safe as one folder or file name: no slashes or colons, no leading dot.
    static func sanitize(_ name: String) -> String {
        let cleaned = name
            .components(separatedBy: CharacterSet(charactersIn: "/\\:\0"))
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let noDots = String(cleaned.drop { $0 == "." }).trimmingCharacters(in: .whitespaces)
        return noDots.isEmpty ? "Imported" : String(noDots.prefix(200))
    }

    /// `name` inside `folder`, or "name (2).ext", "name (3).ext"… when it is taken.
    static func uniqueURL(for name: String, in folder: URL) -> URL {
        let candidate = folder.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: candidate.path) else { return candidate }
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var number = 2
        while true {
            let next = ext.isEmpty ? "\(base) (\(number))" : "\(base) (\(number)).\(ext)"
            let url = folder.appendingPathComponent(next)
            if !FileManager.default.fileExists(atPath: url.path) {
                return url
            }
            number += 1
        }
    }

    // MARK: Copying

    /// Copies everything in `plan` under `root`. Series folders that already exist get the new
    /// chapters added beside the old ones; nothing is overwritten. `progress` gets (done, total).
    static func perform(
        _ plan: Plan,
        seriesName: String,
        root: URL,
        progress: (Int, Int) -> Void = { _, _ in }
    ) -> Outcome {
        let fileManager = FileManager.default
        var outcome = Outcome()
        var done = 0
        let total = plan.stepCount
        progress(0, total)
        func step(_ item: Item, into folder: URL, body: () throws -> Void) {
            do {
                try withAccess(item.url) { try body() }
                outcome.imported += 1
                let name = folder.lastPathComponent
                if !outcome.series.contains(name) {
                    outcome.series.append(name)
                }
            } catch {
                outcome.failures.append(Failure(name: item.name, message: error.localizedDescription))
            }
            done += 1
            progress(done, total)
        }
        try? fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        var touched: [URL] = []
        for item in plan.seriesFolders {
            let folder = root.appendingPathComponent(sanitize(item.name), isDirectory: true)
            step(item, into: folder) { try mergeSeries(item.url, into: folder) }
            touched.append(folder)
        }
        if !plan.loose.isEmpty {
            let folder = root.appendingPathComponent(sanitize(seriesName), isDirectory: true)
            try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            let images = plan.loose.filter { $0.kind == .image }
            var imageChapter: URL?
            for item in plan.loose {
                step(item, into: folder) {
                    if item.kind == .image {
                        let index = (images.firstIndex(of: item) ?? 0) + 1
                        try copyImage(item, number: index, into: folder, chapter: &imageChapter)
                    } else {
                        try fileManager.copyItem(at: item.url, to: uniqueURL(for: item.name, in: folder))
                    }
                }
            }
            touched.append(folder)
        }
        for folder in touched {
            addCoverIfMissing(folder)
        }
        return outcome
    }

    /// Loose images go, renumbered in order, into one new "Chapter N" folder.
    private static func copyImage(_ item: Item, number: Int, into folder: URL, chapter: inout URL?) throws {
        let target = chapter ?? uniqueURL(for: nextChapterName(in: folder), in: folder)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        chapter = target
        let page = String(format: "%03d.%@", number, item.url.pathExtension.lowercased())
        try FileManager.default.copyItem(at: item.url, to: target.appendingPathComponent(page))
    }

    /// A whole series folder: copied as is when new, else its chapters are added to the one
    /// already there (a cover or details.json already there is kept).
    private static func mergeSeries(_ source: URL, into folder: URL) throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: folder.path) else {
            try fileManager.copyItem(at: source, to: folder)
            return
        }
        for child in visibleChildren(of: source) {
            let target = folder.appendingPathComponent(child.lastPathComponent)
            if isChapter(child) {
                try fileManager.copyItem(at: child, to: uniqueURL(for: child.lastPathComponent, in: folder))
            } else if !fileManager.fileExists(atPath: target.path) {
                try fileManager.copyItem(at: child, to: target)
            }
        }
    }

    /// "Chapter N" for loose images, after the chapters the series already has.
    static func nextChapterName(in folder: URL) -> String {
        let chapters = visibleChildren(of: folder).filter(isChapter)
        return "Chapter \(chapters.count + 1)"
    }

    /// J2K's local source uses the first page as the cover when there is no cover file; this
    /// writes it as `cover.<ext>` so the library and details show it.
    static func addCoverIfMissing(_ folder: URL) {
        let children = visibleChildren(of: folder)
        let hasCover = children.contains {
            $0.deletingPathExtension().lastPathComponent.lowercased() == "cover"
                && LocalSource.imageExtensions.contains($0.pathExtension.lowercased())
        }
        guard !hasCover else { return }
        let chapters = children
            .filter(isChapter)
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        guard let first = chapters.first else { return }
        if isFolder(first) {
            let image = visibleChildren(of: first)
                .filter { LocalSource.imageExtensions.contains($0.pathExtension.lowercased()) }
                .min { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            if let image {
                try? FileManager.default.copyItem(
                    at: image,
                    to: folder.appendingPathComponent("cover.\(image.pathExtension.lowercased())")
                )
            }
            return
        }
        guard let archive = try? ZipArchive(url: first),
              let entry = archive.entries.map(\.name)
                  .filter({
                      LocalSource.imageExtensions.contains(($0 as NSString).pathExtension.lowercased())
                          && !$0.hasPrefix("__MACOSX")
                  })
                  .min(by: { $0.localizedStandardCompare($1) == .orderedAscending }),
              let data = try? archive.data(for: entry) else { return }
        let ext = (entry as NSString).pathExtension.lowercased()
        try? data.write(to: folder.appendingPathComponent("cover.\(ext)"))
    }

    // MARK: Helpers

    /// Runs `body` with access to a security-scoped URL from the Files picker or "Open in".
    static func withAccess<T>(_ url: URL, _ body: () throws -> T) rethrows -> T {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                url.stopAccessingSecurityScopedResource()
            }
        }
        return try body()
    }

    private static func visibleChildren(of folder: URL) -> [URL] {
        let children = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isDirectoryKey]
        )
        return (children ?? [])
            .filter { !$0.lastPathComponent.hasPrefix(".") && !$0.lastPathComponent.hasPrefix("__MACOSX") }
    }

    /// A chapter inside a series folder: an archive or a folder.
    private static func isChapter(_ url: URL) -> Bool {
        isFolder(url) || LocalSource.archiveExtensions.contains(url.pathExtension.lowercased())
    }

    private static func isFolder(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
    }

    /// `text` without the trailing match of `pattern`, unless nothing would be left.
    private static func strip(_ pattern: String, from text: String) -> String? {
        guard let range = text.range(of: pattern, options: .regularExpression), !range.isEmpty else { return nil }
        let shorter = String(text[..<range.lowerBound])
        return trimSeparators(shorter).isEmpty ? nil : shorter
    }

    private static func trimSeparators(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet(charactersIn: " -–_.,:;~").union(.whitespacesAndNewlines))
    }
}
