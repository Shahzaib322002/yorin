// Signs the extension runtime's manifest with Ed25519 (docs/ios-on-device-extensions.md): the app checks the
// signature against the public key built into it (YORIN_RUNTIME_PUBLIC_KEY) before it downloads the archive the
// manifest names. Used by package.sh:
//
//   swift sign-manifest.swift <private key file> <manifest.json> <signed output>   writes {manifest, signature}
//   swift sign-manifest.swift --new-key <private key file>                          makes a key (mode 600)
//   swift sign-manifest.swift --public-key <private key file>                        prints the public key (base64)
//
// The private key file holds the raw 32-byte key, base64. It never goes in the repo; this script never prints it.
import CryptoKit
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func readKey(_ path: String) -> Curve25519.Signing.PrivateKey {
    guard let text = try? String(contentsOfFile: path, encoding: .utf8),
          let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw)
    else { fail("No signing key at \(path) (make one with --new-key)") }
    return key
}

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case "--new-key":
    guard args.count == 2 else { fail("usage: --new-key <file>") }
    if FileManager.default.fileExists(atPath: args[1]) { fail("\(args[1]) exists already") }
    let key = Curve25519.Signing.PrivateKey()
    FileManager.default.createFile(
        atPath: args[1], contents: Data(key.rawRepresentation.base64EncodedString().utf8),
        attributes: [.posixPermissions: 0o600]
    )
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "--public-key":
    guard args.count == 2 else { fail("usage: --public-key <file>") }
    print(readKey(args[1]).publicKey.rawRepresentation.base64EncodedString())
default:
    guard args.count == 3 else { fail("usage: <key file> <manifest.json> <signed output>") }
    let key = readKey(args[0])
    guard let manifest = FileManager.default.contents(atPath: args[1]) else { fail("No manifest at \(args[1])") }
    let signature = try key.signature(for: manifest)
    let envelope = try JSONSerialization.data(withJSONObject: [
        "manifest": manifest.base64EncodedString(), "signature": signature.base64EncodedString(),
    ], options: [.sortedKeys])
    try envelope.write(to: URL(fileURLWithPath: args[2]))
}
