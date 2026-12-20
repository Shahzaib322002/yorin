import Foundation

public extension StremioImportRules {
    struct LocalResume: Equatable, Sendable {
        public var videoId: String
        public var positionMs: Int64
        public var durationMs: Int64?
        public var lastWatched: Int64?

        public init(videoId: String, positionMs: Int64, durationMs: Int64?, lastWatched: Int64?) {
            self.videoId = videoId
            self.positionMs = positionMs
            self.durationMs = durationMs
            self.lastWatched = lastWatched
        }
    }

    /// A title as Yorin has it; `inLibrary` is `Media.favorite`.
    struct Local: Equatable, Sendable {
        public var inLibrary: Bool
        public var categories: [String]
        public var watched: Bool
        public var watchedVideoIds: Set<String>
        public var resume: LocalResume?

        public init(
            inLibrary: Bool, categories: [String], watched: Bool, watchedVideoIds: Set<String>, resume: LocalResume?
        ) {
            self.inLibrary = inLibrary
            self.categories = categories
            self.watched = watched
            self.watchedVideoIds = watchedVideoIds
            self.resume = resume
        }
    }

    /// A mapped `Entry` with its episodes decoded.
    struct Imported: Equatable, Sendable {
        public var inLibrary: Bool
        public var watched: Bool?
        public var watchedVideoIds: Set<String>
        public var resume: Resume?
        public var lastWatched: Int64?
        public var mtime: Int64

        public init(
            inLibrary: Bool, watched: Bool?, watchedVideoIds: Set<String>, resume: Resume?, lastWatched: Int64?,
            mtime: Int64
        ) {
            self.inLibrary = inLibrary
            self.watched = watched
            self.watchedVideoIds = watchedVideoIds
            self.resume = resume
            self.lastWatched = lastWatched
            self.mtime = mtime
        }
    }

    struct Options: Equatable, Sendable {
        public var library: Bool
        public var progress: Bool

        public init(library: Bool = true, progress: Bool = true) {
            self.library = library
            self.progress = progress
        }
    }

    enum Action: String, Sendable {
        case added, updated, alreadyThere, notChanged, nothingToImport
    }

    struct Merge: Equatable, Sendable {
        public var action: Action
        public var result: Local?
    }

    /// Behaviour 5: nothing is lost; only items changed since `lastImportMtime` are looked at.
    static func merge(local: Local?, imported: Imported, lastImportMtime: Int64?, options: Options) -> Merge {
        if let lastImportMtime, imported.mtime <= lastImportMtime {
            return Merge(action: .notChanged, result: local)
        }
        let inLibrary = options.library && imported.inLibrary
        let watched = options.progress && imported.watched == true
        let ids = options.progress ? imported.watchedVideoIds : []
        let resume = options.progress ? imported.resume.map {
            LocalResume(
                videoId: $0.videoId, positionMs: $0.positionMs, durationMs: $0.durationMs,
                lastWatched: imported.lastWatched
            )
        } : nil
        guard let local else {
            if !inLibrary, !watched, ids.isEmpty, resume == nil {
                return Merge(action: .nothingToImport, result: nil)
            }
            return Merge(
                action: .added,
                result: Local(
                    inLibrary: inLibrary,
                    categories: [],
                    watched: watched,
                    watchedVideoIds: ids,
                    resume: resume
                )
            )
        }
        var newer = false
        if let resume {
            if let localResume = local.resume {
                if let stamp = resume.lastWatched {
                    newer = stamp > (localResume.lastWatched ?? Int64.min)
                }
            } else {
                newer = true
            }
        }
        var result = local
        result.inLibrary = local.inLibrary || inLibrary
        result.watched = local.watched || watched
        result.watchedVideoIds = local.watchedVideoIds.union(ids)
        if newer {
            result.resume = resume
        }
        return Merge(action: result == local ? .alreadyThere : .updated, result: result)
    }
}
