import Foundation

/// One `reportProgress` update of a running `resolveBookFile` (`@libs/progress`). The runtime has already cleaned
/// it: a known phase, a plain message of at most 120 characters, whole seconds from 0 to 60.
public struct NovelResolveProgress: Sendable, Hashable, Decodable {
    public var phase: String
    public var message: String?
    public var remainingSeconds: Int?

    public init(phase: String, message: String? = nil, remainingSeconds: Int? = nil) {
        self.phase = phase
        self.message = message
        self.remainingSeconds = remainingSeconds
    }

    /// Reads the runtime's JSON; nil when it is not an update (the host ignores it).
    static func decode(_ json: String) -> NovelResolveProgress? {
        try? JSONDecoder().decode(NovelResolveProgress.self, from: Data(json.utf8))
    }

    /// "Waiting for the download link — 12s": the plugin's message wins over the phase's default.
    public var text: String {
        let defaults = [
            "preparing": "Preparing the download",
            "checking": "Checking the source",
            "waiting": "Waiting for the download link",
            "resolving": "Getting the download link",
            "downloading": "Downloading",
        ]
        let trimmed = message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let base = trimmed.isEmpty ? defaults[phase] ?? "Preparing the download" : trimmed
        guard let left = remainingSeconds, left >= 0 else { return base }
        return "\(base) — \(min(60, left))s"
    }
}
