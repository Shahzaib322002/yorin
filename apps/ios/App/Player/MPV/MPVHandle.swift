import Foundation
import Libmpv

/// Thin Swift helpers over a libmpv handle. libmpv's client API is thread-safe; `MPVEngine` calls it from the main
/// actor only.
struct MPVHandle: @unchecked Sendable {
    let raw: OpaquePointer

    @discardableResult
    func setOption(_ name: String, _ value: String) -> Int32 {
        mpv_set_option_string(raw, name, value)
    }

    @discardableResult
    func set(_ name: String, _ value: String) -> Int32 {
        mpv_set_property_string(raw, name, value)
    }

    func set(_ name: String, flag: Bool) {
        var value: Int32 = flag ? 1 : 0
        mpv_set_property(raw, name, MPV_FORMAT_FLAG, &value)
    }

    func set(_ name: String, double: Double) {
        var value = double
        mpv_set_property(raw, name, MPV_FORMAT_DOUBLE, &value)
    }

    func string(_ name: String) -> String? {
        guard let value = mpv_get_property_string(raw, name) else { return nil }
        defer { mpv_free(value) }
        return String(cString: value)
    }

    func double(_ name: String) -> Double? {
        var value = 0.0
        return mpv_get_property(raw, name, MPV_FORMAT_DOUBLE, &value) >= 0 && value.isFinite ? value : nil
    }

    func flag(_ name: String) -> Bool? {
        var value: Int32 = 0
        return mpv_get_property(raw, name, MPV_FORMAT_FLAG, &value) >= 0 ? value != 0 : nil
    }

    func int(_ name: String) -> Int64? {
        var value: Int64 = 0
        return mpv_get_property(raw, name, MPV_FORMAT_INT64, &value) >= 0 ? value : nil
    }

    /// Runs a command given as separate arguments (no quoting needed); returns mpv's status (< 0 is an error).
    @discardableResult
    func command(_ args: [String]) -> Int32 {
        var cargs: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) } + [nil]
        defer {
            for arg in cargs {
                free(arg)
            }
        }
        return cargs.withUnsafeMutableBufferPointer { buffer in
            buffer.baseAddress!.withMemoryRebound(to: UnsafePointer<CChar>?.self, capacity: buffer.count) {
                mpv_command(raw, $0)
            }
        }
    }

    func observe(_ name: String, _ format: mpv_format) {
        mpv_observe_property(raw, 0, name, format)
    }

    static func message(_ status: Int32) -> String {
        String(cString: mpv_error_string(status))
    }
}

/// The handle crosses to a background queue once, to be destroyed there (it waits for mpv's threads).
struct MPVDestroyer: @unchecked Sendable {
    let raw: OpaquePointer

    func destroy() {
        mpv_set_wakeup_callback(raw, nil, nil)
        DispatchQueue.global(qos: .utility).async {
            mpv_terminate_destroy(raw)
        }
    }
}

/// What libmpv's wakeup callback holds: a weak way back to the engine, safe to touch from mpv's thread.
final class MPVWakeup: @unchecked Sendable {
    @MainActor weak var engine: MPVEngine?
    private let lock = NSLock()
    private var scheduled = false

    /// Called on an mpv thread: one drain on the main actor per burst of events.
    func wake() {
        lock.lock()
        let already = scheduled
        scheduled = true
        lock.unlock()
        guard !already else { return }
        DispatchQueue.main.async { [self] in
            lock.lock()
            scheduled = false
            lock.unlock()
            MainActor.assumeIsolated { engine?.drainEvents() }
        }
    }
}
