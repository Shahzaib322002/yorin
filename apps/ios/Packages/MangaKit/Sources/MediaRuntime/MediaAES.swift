import CommonCrypto
import Foundation

/// `__mediaHost.aes`: synchronous AES decryption with CommonCrypto (docs/MEDIA-HOST.md).
public enum MediaAES {
    public enum Mode: String, Sendable {
        case cbc, ctr, ecb
    }

    public struct Failure: Error, Sendable, Hashable, LocalizedError {
        public let message: String
        public var errorDescription: String? {
            message
        }
    }

    /// Handles one bridge request: `{op, mode, keyHex, ivHex, dataB64, padding}` →
    /// `{"dataB64": …}` or `{"error": …}`.
    public static func handle(_ requestJSON: String) -> String {
        do {
            let request = try JSONValue.parse(requestJSON)
            guard (request["op"]?.string ?? "decrypt") == "decrypt" else { throw Failure(message: "unsupported op") }
            guard let mode = Mode(rawValue: request["mode"]?.string?.lowercased() ?? "") else {
                throw Failure(message: "unsupported mode \(request["mode"]?.string ?? "")")
            }
            guard let data = Data(base64Encoded: request["dataB64"]?.string ?? "", options: .ignoreUnknownCharacters)
            else { throw Failure(message: "dataB64 is not Base64") }
            let plain = try decrypt(
                mode: mode,
                key: hex(request["keyHex"]?.string ?? ""),
                iv: hex(request["ivHex"]?.string ?? ""),
                data: data,
                pkcs7: mode != .ctr && (request["padding"]?.string ?? "pkcs7") == "pkcs7"
            )
            return JSONValue.object(["dataB64": .string(plain.base64EncodedString())]).jsonString
        } catch {
            return JSONValue.object(["error": .string(error.localizedDescription)]).jsonString
        }
    }

    /// Decrypts `data`. CTR increments the whole 128-bit counter big-endian (`AES/CTR/NoPadding`).
    public static func decrypt(mode: Mode, key: Data, iv: Data, data: Data, pkcs7: Bool) throws -> Data {
        guard [16, 24, 32].contains(key.count) else {
            throw Failure(message: "bad key length \(key.count * 8) bits (AES needs 128, 192 or 256)")
        }
        if mode != .ecb, iv.count != 16 {
            throw Failure(message: "the IV must be 16 bytes")
        }
        if mode != .ctr, data.count % 16 != 0 {
            throw Failure(message: "data is not a multiple of 16 bytes")
        }
        let plain = try crypt(mode: mode, key: key, iv: iv, data: data)
        return pkcs7 ? try unpad(plain) : plain
    }

    private static func crypt(mode: Mode, key: Data, iv: Data, data: Data) throws -> Data {
        var cryptor: CCCryptorRef?
        let ccMode = switch mode {
        case .cbc: CCMode(kCCModeCBC)
        case .ctr: CCMode(kCCModeCTR)
        case .ecb: CCMode(kCCModeECB)
        }
        let options = mode == .ctr ? CCModeOptions(kCCModeOptionCTR_BE) : 0
        let created = key.withUnsafeBytes { keyBytes in
            iv.withUnsafeBytes { ivBytes in
                CCCryptorCreateWithMode(
                    CCOperation(kCCDecrypt), ccMode, CCAlgorithm(kCCAlgorithmAES), CCPadding(ccNoPadding),
                    mode == .ecb ? nil : ivBytes.baseAddress, keyBytes.baseAddress, key.count,
                    nil, 0, 0, options, &cryptor
                )
            }
        }
        guard created == kCCSuccess, let cryptor else { throw Failure(message: "AES setup failed (\(created))") }
        defer { CCCryptorRelease(cryptor) }
        var output = Data(count: data.count + 16)
        var moved = 0
        let status = output.withUnsafeMutableBytes { out in
            data.withUnsafeBytes { input in
                CCCryptorUpdate(cryptor, input.baseAddress, data.count, out.baseAddress, out.count, &moved)
            }
        }
        guard status == kCCSuccess else { throw Failure(message: "AES decryption failed (\(status))") }
        return output.prefix(moved)
    }

    private static func unpad(_ data: Data) throws -> Data {
        guard let last = data.last, (1 ... 16).contains(last), Int(last) <= data.count,
              data.suffix(Int(last)).allSatisfy({ $0 == last })
        else { throw Failure(message: "bad padding") }
        return data.dropLast(Int(last))
    }

    static func hex(_ text: String) throws -> Data {
        guard text.count.isMultiple(of: 2) else { throw Failure(message: "not a hex string") }
        var data = Data(capacity: text.count / 2)
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: 2)
            guard let byte = UInt8(text[index ..< next], radix: 16) else { throw Failure(message: "not a hex string") }
            data.append(byte)
            index = next
        }
        return data
    }
}
