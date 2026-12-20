import CryptoKit
import Foundation
@testable import SourceRuntime
import Testing

/// The runtime download's checks (signed manifest, size and SHA-256, unpacking) and the source settings' JSON.
struct LocalRuntimeTests {
    private static let manifest = LocalRuntimeManifest(
        format: 1, version: "1.0",
        archives: ["device": .init(url: "runtime-device.zip", size: 3, sha256: String(repeating: "0", count: 64), installedSize: 9)]
    )

    private static func envelope(_ manifest: Data, key: Curve25519.Signing.PrivateKey) throws -> Data {
        let signature = try key.signature(for: manifest)
        return try JSONEncoder().encode(LocalRuntimeManifest.Envelope(
            manifest: manifest.base64EncodedString(), signature: signature.base64EncodedString()
        ))
    }

    @Test func acceptsOnlyTheBuiltInKey() throws {
        let key = Curve25519.Signing.PrivateKey()
        let bytes = try JSONEncoder().encode(Self.manifest)
        let signed = try Self.envelope(bytes, key: key)
        let read = try LocalRuntimeManifest.verified(envelope: signed, publicKey: key.publicKey.rawRepresentation)
        #expect(read == Self.manifest)
        #expect(try read.archive(for: "device").installedSize == 9)
        #expect(throws: LocalRuntimeManifest.Failure.noArchive("simulator")) { try read.archive(for: "simulator") }

        let other = Curve25519.Signing.PrivateKey()
        #expect(throws: LocalRuntimeManifest.Failure.badSignature) {
            try LocalRuntimeManifest.verified(envelope: signed, publicKey: other.publicKey.rawRepresentation)
        }
        // A manifest changed after signing.
        var envelope = try JSONDecoder().decode(LocalRuntimeManifest.Envelope.self, from: signed)
        var changed = Self.manifest
        changed.version = "9.9"
        envelope.manifest = try JSONEncoder().encode(changed).base64EncodedString()
        #expect(throws: LocalRuntimeManifest.Failure.badSignature) {
            try LocalRuntimeManifest.verified(envelope: JSONEncoder().encode(envelope), publicKey: key.publicKey.rawRepresentation)
        }
        #expect(throws: LocalRuntimeManifest.Failure.malformed) {
            try LocalRuntimeManifest.verified(envelope: Data("{}".utf8), publicKey: key.publicKey.rawRepresentation)
        }
    }

    @Test func checksTheArchiveThenUnpacksInsideItsFolder() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let zip = dir.appendingPathComponent("r.zip")
        try Self.storedZip(["home/lib/modules": Data("jimage".utf8), "jars/host.jar": Data("jar".utf8)]).write(to: zip)
        let size = Int64(try Data(contentsOf: zip).count)
        let sha = SHA256.hash(data: try Data(contentsOf: zip)).map { String(format: "%02x", $0) }.joined()
        let good = LocalRuntimeManifest.Archive(url: "r.zip", size: size, sha256: sha, installedSize: 9)
        try LocalRuntimeManifest.check(zip, against: good)
        #expect(throws: LocalRuntimeManifest.Failure.sizeMismatch) {
            try LocalRuntimeManifest.check(zip, against: .init(url: "", size: size + 1, sha256: sha, installedSize: 0))
        }
        #expect(throws: LocalRuntimeManifest.Failure.checksumMismatch) {
            try LocalRuntimeManifest.check(zip, against: .init(url: "", size: size, sha256: String(sha.reversed()), installedSize: 0))
        }
        let out = dir.appendingPathComponent("out")
        try LocalRuntimeManifest.unpack(zip, into: out)
        #expect(try String(contentsOf: out.appendingPathComponent("home/lib/modules"), encoding: .utf8) == "jimage")
        #expect(FileManager.default.fileExists(atPath: out.appendingPathComponent("jars/host.jar").path))

        let evil = dir.appendingPathComponent("evil.zip")
        try Self.storedZip(["../escape.txt": Data("x".utf8)]).write(to: evil)
        #expect(throws: LocalRuntimeManifest.Failure.unsafePath("../escape.txt")) {
            try LocalRuntimeManifest.unpack(evil, into: dir.appendingPathComponent("out2"))
        }
        #expect(LocalRuntimeManifest.url(of: good, manifestURL: URL(string: "https://example.org/rt/runtime.json")!)?
            .absoluteString == "https://example.org/rt/r.zip")
    }

    @Test func readsASourceSettingsScreen() throws {
        let json = #"""
        {"preferences":[
          {"type":"list","key":"domain","title":"Domain","summary":"%s","enabled":true,"visible":true,
           "entries":["Main","Mirror"],"entryValues":["a","b"],"value":"b"},
          {"type":"switch","key":"nsfw","title":"Show adult","enabled":true,"visible":true,"value":true},
          {"type":"editText","key":"base","title":"Address","enabled":false,"visible":true,"value":"x","dialogTitle":"Edit"},
          {"type":"multiSelectList","key":"langs","title":"Languages","enabled":true,"visible":true,
           "entries":["English"],"entryValues":["en"],"values":["en"]},
          {"type":"checkBox","key":"hidden","title":"Hidden","enabled":true,"visible":false,"value":false},
          {"type":"category","key":"","title":"More","enabled":true,"visible":true,"preferences":[
            {"type":"preference","key":"about","title":"About","enabled":true,"visible":true}]}
        ],"rejected":["domain"]}
        """#
        let (list, rejected) = try LocalSourcePreference.decode(Data(json.utf8))
        #expect(rejected == ["domain"])
        #expect(list.map(\.key) == ["domain", "nsfw", "base", "langs", ""])
        #expect(list[0].kind == .list(entries: ["Main", "Mirror"], values: ["a", "b"], value: "b"))
        #expect(list[1].kind == .toggle(true))
        #expect(list[2].enabled == false)
        #expect(list[3].kind == .multiSelect(entries: ["English"], values: ["en"], selected: ["en"]))
        if case let .category(children) = list[4].kind {
            #expect(children.first?.kind == .info)
        } else {
            Issue.record("not a category")
        }
    }

    /// A zip with stored (uncompressed) entries.
    static func storedZip(_ files: [String: Data]) -> Data {
        var out = Data()
        var central = Data()
        func le16(_ v: Int) -> Data { withUnsafeBytes(of: UInt16(v).littleEndian) { Data($0) } }
        func le32(_ v: Int) -> Data { withUnsafeBytes(of: UInt32(truncatingIfNeeded: v).littleEndian) { Data($0) } }
        for (name, data) in files.sorted(by: { $0.key < $1.key }) {
            let offset = out.count
            let crc = Self.crc32(data)
            let nameBytes = Data(name.utf8)
            let local: [Data] = [
                le32(0x0403_4B50), le16(20), le16(0), le16(0), le16(0), le16(0), le32(crc),
                le32(data.count), le32(data.count), le16(nameBytes.count), le16(0), nameBytes, data,
            ]
            out.append(contentsOf: local.joined())
            let entry: [Data] = [
                le32(0x0201_4B50), le16(20), le16(20), le16(0), le16(0), le16(0), le16(0), le32(crc),
                le32(data.count), le32(data.count), le16(nameBytes.count), le16(0), le16(0), le16(0), le16(0),
                le32(0), le32(offset), nameBytes,
            ]
            central.append(contentsOf: entry.joined())
        }
        let start = out.count
        out += central
        let end: [Data] = [
            le32(0x0605_4B50), le16(0), le16(0), le16(files.count), le16(files.count), le32(central.count),
            le32(start), le16(0),
        ]
        out.append(contentsOf: end.joined())
        return out
    }

    private static func crc32(_ data: Data) -> Int {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0 ..< 8 {
                crc = crc & 1 != 0 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1
            }
        }
        return Int(~crc)
    }
}
