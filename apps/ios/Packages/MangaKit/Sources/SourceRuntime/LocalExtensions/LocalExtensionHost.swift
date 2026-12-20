import Foundation

/// The Mihon extension host running on this device (docs/ios-on-device-extensions.md): one call, a method name and
/// a JSON object in, the answer's `result` out. The app's implementation runs the host in the in-process Java VM;
/// tests use a fake.
public protocol LocalExtensionHost: Sendable {
    /// The JSON of the answer's `result`; throws `LocalExtensionError` for an `error` answer.
    func call(_ method: String, json: Data) async throws -> Data
}

/// An `error` answer of the host: its code (`network`, `http`, `unsupported`, `untrusted`, `unknownSource`, …) and
/// message.
public struct LocalExtensionError: Error, Equatable, Sendable, LocalizedError {
    public let code: String
    public let message: String

    public init(code: String, message: String) {
        self.code = code
        self.message = message
    }

    public var errorDescription: String? {
        message
    }
}

public extension LocalExtensionHost {
    /// Calls `method` with `args` (a JSON object) and decodes the result as `T`.
    func call<T: Decodable>(_ method: String, _ args: [String: any Sendable] = [:], as _: T.Type) async throws -> T {
        let json = try JSONSerialization.data(withJSONObject: args)
        let data = try await call(method, json: json)
        return try JSONDecoder().decode(T.self, from: data)
    }
}

/// Splits a host answer (`{"result": …}` or `{"error": {code, message}}`) into the result's JSON or the error.
public enum LocalExtensionAnswer {
    public static func result(_ answer: Data) throws -> Data {
        guard let object = try JSONSerialization.jsonObject(with: answer, options: [.fragmentsAllowed]) as? [String: Any]
        else { throw LocalExtensionError(code: "failed", message: "The extension host gave no answer") }
        if let error = object["error"] as? [String: Any] {
            throw LocalExtensionError(
                code: error["code"] as? String ?? "failed",
                message: error["message"] as? String ?? "The extension failed"
            )
        }
        return try JSONSerialization.data(withJSONObject: object["result"] ?? NSNull(), options: [.fragmentsAllowed])
    }
}
