import Foundation
import os
import SourceRuntime
import SwiftSoup
import WasmKit

/// HTTP for one Aidoku source, through the app's `HTTPClient`, so cookies (including Cloudflare
/// clearance from the in-app browser), the User-Agent and rate limits are shared with every
/// other source.
///
/// WebAssembly calls are synchronous, so `send` blocks the source's queue (never a Swift
/// concurrency thread) until the request finishes.
final class AixNetwork: Sendable {
    let client: HTTPClient
    private let rateLimitsEnabled: Bool
    /// The source's own limit, from `net.set_rate_limit`.
    private let limiter = OSAllocatedUnfairLock<RateLimiter?>(initialState: nil)

    init(client: HTTPClient, rateLimitsEnabled: Bool) {
        self.client = client
        self.rateLimitsEnabled = rateLimitsEnabled
    }

    func setRateLimit(permits: Int, period: Duration) {
        guard rateLimitsEnabled, permits > 0, period > .zero else { return }
        limiter.withLock { $0 = RateLimiter(rules: [RateLimitRule(permits: permits, period: period)]) }
    }

    /// Sends one request, waiting for it.
    func send(_ request: URLRequest) throws -> HTTPResponse {
        try Self.wait { [self] in try await perform(request) }
    }

    /// Sends requests in parallel, waiting for all of them.
    func sendAll(_ requests: [URLRequest]) throws -> [Result<HTTPResponse, Error>] {
        try Self.wait { [self] in
            await withTaskGroup(of: (Int, Result<HTTPResponse, Error>).self) { group in
                for (index, request) in requests.enumerated() {
                    group.addTask {
                        do {
                            return try await (index, .success(self.perform(request)))
                        } catch {
                            return (index, .failure(error))
                        }
                    }
                }
                var results = [Result<HTTPResponse, Error>?](repeating: nil, count: requests.count)
                for await (index, result) in group {
                    results[index] = result
                }
                return results.map { $0 ?? .failure(HTTPError.notHTTP) }
            }
        }
    }

    private func perform(_ request: URLRequest) async throws -> HTTPResponse {
        let limiter = limiter.withLock { $0 }
        return try await client.send(request, rateLimit: limiter, ensureSuccess: false)
    }

    /// Runs `operation` and blocks the calling thread until it finishes.
    static func wait<T: Sendable>(_ operation: @escaping @Sendable () async throws -> T) throws -> T {
        let semaphore = DispatchSemaphore(value: 0)
        let box = OSAllocatedUnfairLock<Result<T, Error>?>(initialState: nil)
        Task.detached {
            let result: Result<T, Error>
            do {
                result = try await .success(operation())
            } catch {
                result = .failure(error)
            }
            box.withLock { $0 = result }
            semaphore.signal()
        }
        semaphore.wait()
        guard let result = box.withLock({ $0 }) else { throw HTTPError.notHTTP }
        return try result.get()
    }
}

/// A request the source is building, and its response once sent.
final class NetRequest {
    static let methods = ["GET", "POST", "PUT", "HEAD", "DELETE", "PATCH", "OPTIONS", "CONNECT", "TRACE"]

    let method: String
    var url: URL?
    var headers: [(String, String)] = []
    var body: Data?
    var timeout: TimeInterval?
    var response: HTTPResponse?

    init(method: String) {
        self.method = method
    }

    var urlRequest: URLRequest? {
        guard let url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        if let timeout, timeout > 0 {
            request.timeoutInterval = timeout
        }
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        return request
    }

    static func url(from string: String) -> URL? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), url.scheme != nil {
            return url
        }
        let allowed = CharacterSet.urlQueryAllowed.union(CharacterSet(charactersIn: "#%"))
        return trimmed.addingPercentEncoding(withAllowedCharacters: allowed).flatMap(URL.init(string:))
    }
}

/// `net` result codes (`RequestError` in aidoku-rs).
private enum NetCode {
    static let invalidDescriptor: Int32 = -1
    static let invalidString: Int32 = -2
    static let invalidMethod: Int32 = -3
    static let invalidURL: Int32 = -4
    static let invalidHTML: Int32 = -5
    static let missingData: Int32 = -7
    static let missingResponse: Int32 = -8
    static let requestError: Int32 = -10
    static let failedMemoryWrite: Int32 = -11
    static let notAnImage: Int32 = -12
}

extension AixImports {
    private static func request(_ instance: AixInstance, _ args: [Value]) -> NetRequest? {
        instance.descriptors.get(args.i32(0), as: NetRequest.self)
    }

    /// The response of the request in `args[0]`, or the error code to return.
    private static func response(_ instance: AixInstance, _ args: [Value]) -> Result<HTTPResponse, NetError> {
        guard let request = request(instance, args) else { return .failure(NetError(NetCode.invalidDescriptor)) }
        guard let response = request.response else { return .failure(NetError(NetCode.missingResponse)) }
        return .success(response)
    }

    private struct NetError: Error {
        let code: Int32
        init(_ code: Int32) {
            self.code = code
        }
    }

    private static func send(_ instance: AixInstance, rid: Int32) -> Int32 {
        guard let request = instance.descriptors.get(rid, as: NetRequest.self) else { return NetCode.invalidDescriptor }
        guard let urlRequest = request.urlRequest else { return NetCode.invalidURL }
        do {
            request.response = try instance.host.network.send(urlRequest)
            return 0
        } catch {
            instance.lastHostError = error
            instance.host.log("Request failed: \(urlRequest.url?.absoluteString ?? "") \(error.localizedDescription)")
            return NetCode.requestError
        }
    }

    static let net: [String: Handler] = netRequestHandlers.merging(netResponseHandlers) { first, _ in first }

    private static let netRequestHandlers: [String: Handler] = [
        "init": { instance, args in
            let index = Int(args.u32(0))
            guard NetRequest.methods.indices.contains(index) else { return result(NetCode.invalidMethod) }
            return result(instance.descriptors.add(NetRequest(method: NetRequest.methods[index])))
        },
        "set_url": { instance, args in
            let string = try instance.readString(args.u32(1), count: args.int(2))
            guard let url = NetRequest.url(from: string) else { return result(NetCode.invalidURL) }
            guard let request = request(instance, args) else { return result(NetCode.invalidDescriptor) }
            request.url = url
            return result(0)
        },
        "set_header": { instance, args in
            let name = try instance.readString(args.u32(1), count: args.int(2))
            let value = try instance.readString(args.u32(3), count: args.int(4))
            guard let request = request(instance, args) else { return result(NetCode.invalidDescriptor) }
            request.headers.removeAll { $0.0.caseInsensitiveCompare(name) == .orderedSame }
            request.headers.append((name, value))
            return result(0)
        },
        "set_body": { instance, args in
            let body = try instance.read(args.u32(1), count: args.int(2))
            guard let request = request(instance, args) else { return result(NetCode.invalidDescriptor) }
            request.body = Data(body)
            return result(0)
        },
        "set_timeout": { instance, args in
            guard let request = request(instance, args) else { return result(NetCode.invalidDescriptor) }
            request.timeout = args.f64(1)
            return result(0)
        },
        "send": { instance, args in result(send(instance, rid: args.i32(0))) },
        "send_all": { instance, args in
            let count = args.int(1)
            let pointer = args.u32(0)
            let rids = try (0 ..< count).map { try instance.readInt32(at: pointer + UInt32($0 * 4)) }
            let codes = sendAll(instance, rids: rids)
            let bytes = codes.flatMap { code in withUnsafeBytes(of: code.littleEndian) { Array($0) } }
            try instance.write(bytes, at: pointer)
            return result(codes.allSatisfy { $0 == 0 } ? 0 : NetCode.requestError)
        },
        "set_rate_limit": { instance, args in
            let seconds = Int64(args.i32(1)) * [1, 60, 3600][Int(min(max(args.i32(2), 0), 2))]
            instance.host.network.setRateLimit(permits: Int(args.i32(0)), period: .seconds(seconds))
            return []
        },
    ]

    private static func sendAll(_ instance: AixInstance, rids: [Int32]) -> [Int32] {
        let requests = rids.map { instance.descriptors.get($0, as: NetRequest.self) }
        let prepared = requests.compactMap { $0?.urlRequest }
        guard prepared.count == requests.count else {
            return rids.map { _ in NetCode.invalidDescriptor }
        }
        do {
            let results = try instance.host.network.sendAll(prepared)
            return zip(requests, results).map { request, outcome in
                switch outcome {
                case let .success(response):
                    request?.response = response
                    return 0
                case let .failure(error):
                    instance.lastHostError = error
                    return NetCode.requestError
                }
            }
        } catch {
            instance.lastHostError = error
            return rids.map { _ in NetCode.requestError }
        }
    }

    private static let netResponseHandlers: [String: Handler] = [
        "data_len": { instance, args in
            switch response(instance, args) {
            case let .success(response): result(Int32(clamping: response.data.count))
            case let .failure(error): result(error.code)
            }
        },
        "read_data": { instance, args in
            switch response(instance, args) {
            case let .success(response):
                let size = args.int(2)
                guard size <= response.data.count else { return result(NetCode.failedMemoryWrite) }
                try instance.write(Array(response.data.prefix(size)), at: args.u32(1))
                return result(0)
            case let .failure(error): return result(error.code)
            }
        },
        "get_image": { instance, args in
            switch response(instance, args) {
            case let .success(response):
                guard let image = HostImage(validating: response.data) else { return result(NetCode.notAnImage) }
                return result(instance.descriptors.add(image))
            case let .failure(error): return result(error.code)
            }
        },
        "get_status_code": { instance, args in
            switch response(instance, args) {
            case let .success(response): result(Int32(response.statusCode))
            case let .failure(error): result(error.code)
            }
        },
        "get_url": { instance, args in
            switch response(instance, args) {
            case let .success(response):
                guard let url = response.url?.absoluteString else { return result(-9) }
                return result(instance.descriptors.add(string: url))
            case let .failure(error): return result(error.code)
            }
        },
        "get_header": { instance, args in
            let name = try instance.readString(args.u32(1), count: args.int(2))
            switch response(instance, args) {
            case let .success(response):
                guard let value = response.response.value(forHTTPHeaderField: name) else {
                    return result(NetCode.missingData)
                }
                return result(instance.descriptors.add(string: value))
            case let .failure(error): return result(error.code)
            }
        },
        "html": { instance, args in
            switch response(instance, args) {
            case let .success(response):
                guard let document = try? SwiftSoup.parse(response.text, response.url?.absoluteString ?? "") else {
                    return result(NetCode.invalidHTML)
                }
                return result(instance.descriptors.add(document))
            case let .failure(error): return result(error.code)
            }
        },
    ]
}
