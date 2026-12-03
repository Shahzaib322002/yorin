import Foundation
import JavaScriptCore

/// Runs JavaScript that sites use to hide data, such as Dean Edwards' packer
/// (`eval(function(p,a,c,k,e,d)…)`). Replaces QuickJS (`app.cash.quickjs`) upstream.
///
/// Each instance owns one `JSContext`, so globals defined by one `evaluate` call are visible
/// to the next, like a `QuickJs` instance inside `use { }`. An instance is not thread-safe:
/// create it, use it within one function, and drop it. For a single script use the static
/// `evaluate(_:)`.
///
/// The context has no network, DOM or timers. Scripts get only the JavaScript built-ins.
public final class JavaScriptEvaluator {
    private let context: JSContext
    private var pendingException: String?

    public init() {
        guard let context = JSContext() else {
            // JSContext() only returns nil when the VM cannot be created at all.
            preconditionFailure("JavaScriptCore could not create a context")
        }
        self.context = context
        context.exceptionHandler = { [weak self] _, exception in
            self?.pendingException = exception?.toString() ?? "Unknown JavaScript error"
        }
    }

    /// Evaluates `script` and returns its completion value as a string, as upstream's
    /// `evaluate(script).toString()` does. Returns `nil` for `undefined` and `null`.
    ///
    /// - Throws: `JavaScriptError.exception` if the script throws or does not parse.
    public func evaluate(_ script: String) throws -> String? {
        pendingException = nil
        let value = context.evaluateScript(script)
        if let message = pendingException {
            pendingException = nil
            throw JavaScriptError.exception(message)
        }
        guard let value, !value.isUndefined, !value.isNull else { return nil }
        return value.toString()
    }

    /// Evaluates one script in a fresh context.
    public static func evaluate(_ script: String) throws -> String? {
        try JavaScriptEvaluator().evaluate(script)
    }

    /// Unpacks a Dean Edwards packed script: strips the leading `eval` and evaluates the rest,
    /// which returns the original source. This is what MangaHere and similar sites need.
    public static func unpack(_ packed: String) throws -> String {
        var script = packed.trimmingCharacters(in: .whitespacesAndNewlines)
        if script.hasPrefix("eval") {
            script.removeFirst(4)
        }
        guard let result = try evaluate(script) else {
            throw JavaScriptError.exception("Packed script produced no value")
        }
        return result
    }
}

public enum JavaScriptError: Error, Equatable, Sendable, LocalizedError {
    case exception(String)

    public var errorDescription: String? {
        switch self {
        case let .exception(message): "JavaScript error: \(message)"
        }
    }
}
