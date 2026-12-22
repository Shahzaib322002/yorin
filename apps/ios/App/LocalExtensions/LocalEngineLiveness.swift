import Foundation

/// When the CloudStream engine on this iPhone counts as stopped, and what to say. Pure, so it is tested alone.
///
/// The engine is a Java VM running Yorin Server's HTTP server. While it converts and loads a large extension (the
/// interpreter runs at full CPU, the garbage collector may thrash) it can be slow to answer; that is not "stopped".
enum LocalEngineLiveness {
    /// Misses in a row before a quiet engine is declared stopped.
    static let missesBeforeStopped = 3
    /// Pauses before the second and third try of a check (the listener can be rebound a moment after the app returns).
    static let retryDelays: [Duration] = [.milliseconds(800), .seconds(2)]

    enum Verdict: Equatable {
        /// Answered.
        case alive
        /// An install, update or removal runs: silence is expected.
        case working
        /// Missed, but not often enough to say anything yet.
        case suspect(misses: Int)
        /// Missed `missesBeforeStopped` times with nothing running.
        case stopped
    }

    /// The verdict after one more check. `busy` is whether an action on the engine is running.
    static func verdict(answered: Bool, busy: Bool, previousMisses: Int) -> Verdict {
        if answered {
            return .alive
        }
        if busy {
            return .working
        }
        let misses = previousMisses + 1
        return misses >= missesBeforeStopped ? .stopped : .suspect(misses: misses)
    }

    /// `server.status` of runtime 7 and newer: never blocks, says whether the listener is up and what the engine does.
    struct Status: Equatable {
        var running: Bool
        var listening: Bool
        var busy: Bool
        /// "downloading", "converting" or "loading" while an extension is being installed.
        var phase: String?
        var extensionName: String?
        var version: String?
        var runtime: Int?

        /// nil for anything that isn't a status (runtime 6 answers `unknownMethod`).
        static func parse(_ data: Data) -> Status? {
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let running = object["running"] as? Bool else { return nil }
            return Status(
                running: running, listening: object["listening"] as? Bool ?? running,
                busy: object["busy"] as? Bool ?? false, phase: object["phase"] as? String,
                extensionName: object["extension"] as? String, version: object["version"] as? String,
                runtime: (object["runtime"] as? NSNumber)?.intValue
            )
        }

        /// The row text for the phase the engine reports; nil when it reports none.
        var phaseText: String? {
            switch phase {
            case "downloading": "Downloading…"
            case "converting": "Preparing for this iPhone…"
            case "loading": "Loading…"
            default: nil
            }
        }
    }

    enum Action: Equatable {
        /// Nothing to do.
        case none
        /// Busy converting or loading: never stopped.
        case working
        /// The listener is gone: stop and start again, then read the address again.
        case rebind
    }

    static func action(for status: Status) -> Action {
        if status.busy {
            return .working
        }
        return status.listening ? .none : .rebind
    }

    /// "Engine 1.2.0 · runtime 7"; parts that are unknown are left out.
    static func versionLine(version: String?, runtime: Int?) -> String {
        var parts: [String] = []
        if let version, !version.isEmpty {
            parts.append("Engine \(version)")
        }
        if let runtime {
            parts.append("runtime \(runtime)")
        }
        return parts.joined(separator: " · ")
    }

    /// The failure text for an error message coming back from the engine, in plain words. The engine reports an
    /// out-of-memory conversion as a failed extension; that is the extension's problem, not "engine stopped".
    static func friendly(_ message: String) -> String {
        let lower = message.lowercased()
        if lower.contains("outofmemory") || lower.contains("java heap space") || lower.contains("gc overhead") {
            return "This extension is too big for this iPhone's memory. Close other apps and try again, "
                + "or use a Yorin server on a computer."
        }
        if lower.contains("too large for this device") || lower.contains("too large to convert") {
            return "This extension is too big for this iPhone's memory. Close other apps and try again."
        }
        if lower.contains("too complex to run on this device") {
            return "This extension is too complex to run on this iPhone."
        }
        return message
    }

    /// Shown once when the engine's listener is gone and the restart didn't bring it back.
    static let relaunchText =
        "The CloudStream engine on this iPhone stopped and can't restart while Yorin runs. "
            + "Close Yorin completely (swipe it away) and open it again."

    /// The status line for an unreachable server: the engine on this iPhone isn't a network server.
    static let unreachableOnThisIPhone =
        "The CloudStream engine on this iPhone isn't answering. Tap Retry; if it keeps failing, "
            + "close Yorin completely and open it again."

    /// The Java heap in megabytes: what the device's memory allows, held under what iOS says is left for this app.
    /// The Java heap is only part of the VM's footprint (class metadata, code, 16 MB native stacks per call, the
    /// interpreter's tables, the app itself), so the heap gets at most 40 % of the memory iOS still gives the app.
    /// A 6 GB iPhone (about 2.8 GB left at launch) gets 768, a 4 GB one (about 1.7 GB) 512, a 3 GB one 256.
    static func heapMegabytes(physicalMemory: UInt64, availableMemory: UInt64?) -> Int64 {
        let byDevice: Int64 = if physicalMemory >= 7_000_000_000 {
            1024
        } else if physicalMemory >= 5_000_000_000 {
            768
        } else if physicalMemory >= 3_500_000_000 {
            512
        } else {
            256
        }
        guard let availableMemory, availableMemory > 0 else { return byDevice }
        let byAvailable = Int64(availableMemory) * 40 / 100 / 1_048_576
        let rounded = byAvailable / 64 * 64
        return min(byDevice, max(256, rounded))
    }
}
