// swiftlint:disable cyclomatic_complexity function_body_length function_parameter_count type_name
import Foundation

/// A setup row's key (`contracts/fixtures/sync/README.md`, "Setup › Keys"): what the item is and where it came from.
public enum SetupKey: Hashable, Sendable {
    case repo(format: String, url: String)
    case ext(format: String, pkg: String)
    case media(repoURL: String, id: String)
    case plugin(format: String, id: String)
    case nuvio(repoURL: String, id: String)
    case addon(format: String, url: String)
    case server(server: String, url: String, user: String)
    case source(id: String)
    case langs

    public enum Parsed: Hashable, Sendable {
        case key(SetupKey)
        /// A kind this contract doesn't know: kept, never applied.
        case unknown(kind: String)
        case invalid
    }

    /// The key's first segment.
    public var kind: String {
        switch self {
        case .repo: "repo"
        case .ext: "ext"
        case .media: "media"
        case .plugin: "plugin"
        case .nuvio: "nuvio"
        case .addon: "addon"
        case .server: "server"
        case .source: "source"
        case .langs: "langs"
        }
    }

    public static let knownKinds: Set<String> = [
        "repo",
        "ext",
        "media",
        "plugin",
        "nuvio",
        "addon",
        "server",
        "source",
        "langs",
    ]
    public static let maxLength = 1024

    // MARK: Writing

    /// `setupKey(item)`: URLs are normalised, escapes applied. Nil when a URL isn't one or a part is empty.
    public var string: String? {
        switch self {
        case let .repo(format, url):
            guard let url = SetupURL.normalize(url), Self.isToken(format) else { return nil }
            return "repo:\(format):\(url)"
        case let .ext(format, pkg):
            guard Self.isToken(format), !pkg.isEmpty else { return nil }
            return "ext:\(format):\(pkg)"
        case let .media(repoURL, id):
            guard let url = SetupURL.normalize(repoURL), !id.isEmpty else { return nil }
            return "media:\(url):\(Self.escape(id))"
        case let .plugin(format, id):
            guard Self.isToken(format), !id.isEmpty else { return nil }
            return "plugin:\(format):\(id)"
        case let .nuvio(repoURL, id):
            guard let url = SetupURL.normalize(repoURL), !id.isEmpty else { return nil }
            return "nuvio:\(url):\(Self.escape(id))"
        case let .addon(format, url):
            guard let url = SetupURL.normalize(url), Self.isToken(format) else { return nil }
            return "addon:\(format):\(url)"
        case let .server(server, url, user):
            guard let url = SetupURL.normalize(url), Self.isToken(server) else { return nil }
            return "server:\(server):\(url)|\(Self.escape(user))"
        case let .source(id):
            guard Self.isDecimal(id) else { return nil }
            return "source:\(id)"
        case .langs:
            return "langs"
        }
    }

    // MARK: Reading

    public static func parse(_ key: String) -> Parsed {
        guard !key.isEmpty, key.utf8.count <= maxLength else { return .invalid }
        let kind: String
        let rest: String?
        if let colon = key.firstIndex(of: ":") {
            kind = String(key[..<colon])
            rest = String(key[key.index(after: colon)...])
        } else {
            kind = key
            rest = nil
        }
        guard !kind.isEmpty else { return .invalid }
        guard knownKinds.contains(kind) else { return .unknown(kind: kind) }
        guard let parsed = parseKnown(kind: kind, rest: rest) else { return .invalid }
        return .key(parsed)
    }

    private static func parseKnown(kind: String, rest: String?) -> SetupKey? {
        if kind == "langs" {
            return rest == nil ? .langs : nil
        }
        guard let rest, !rest.isEmpty else { return nil }
        switch kind {
        case "repo", "addon":
            guard let (format, value) = splitFirst(rest), let url = SetupURL.normalize(value) else { return nil }
            return kind == "repo" ? .repo(format: format, url: url) : .addon(format: format, url: url)
        case "ext", "plugin":
            guard let (format, value) = splitFirst(rest), !value.isEmpty else { return nil }
            return kind == "ext" ? .ext(format: format, pkg: value) : .plugin(format: format, id: value)
        case "media", "nuvio":
            guard let colon = rest.lastIndex(of: ":") else { return nil }
            let id = String(rest[rest.index(after: colon)...])
            guard !id.isEmpty, let url = SetupURL.normalize(String(rest[..<colon])) else { return nil }
            return kind == "media" ? .media(repoURL: url, id: unescape(id)) : .nuvio(repoURL: url, id: unescape(id))
        case "server":
            guard let (server, value) = splitFirst(rest), let bar = value.lastIndex(of: "|"),
                  let url = SetupURL.normalize(String(value[..<bar])) else { return nil }
            return .server(server: server, url: url, user: unescape(String(value[value.index(after: bar)...])))
        case "source":
            return isDecimal(rest) ? .source(id: rest) : nil
        default:
            return nil
        }
    }

    /// `<format>:<value>` split at the first colon; the format must be `[a-z0-9-]+`, the value non-empty.
    private static func splitFirst(_ rest: String) -> (String, String)? {
        guard let colon = rest.firstIndex(of: ":") else { return nil }
        let format = String(rest[..<colon])
        let value = String(rest[rest.index(after: colon)...])
        guard isToken(format), !value.isEmpty else { return nil }
        return (format, value)
    }

    static func isToken(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.allSatisfy { ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == 45 }
    }

    public static func isDecimal(_ text: String) -> Bool {
        let digits = text.hasPrefix("-") ? text.dropFirst() : Substring(text)
        return !digits.isEmpty && digits.utf8.allSatisfy { $0 >= 48 && $0 <= 57 }
    }

    // MARK: Escaping

    /// `%` as `%25`, `:` as `%3A`, `|` as `%7C`, nothing else.
    static func escape(_ text: String) -> String {
        var out = ""
        for char in text {
            switch char {
            case "%": out += "%25"
            case ":": out += "%3A"
            case "|": out += "%7C"
            default: out.append(char)
            }
        }
        return out
    }

    static func unescape(_ text: String) -> String {
        guard text.contains("%") else { return text }
        var out = ""
        var index = text.startIndex
        while index < text.endIndex {
            let char = text[index]
            if char == "%", let end = text.index(index, offsetBy: 3, limitedBy: text.endIndex) {
                switch text[index ..< end].uppercased() {
                case "%25": out.append("%"); index = end; continue
                case "%3A": out.append(":"); index = end; continue
                case "%7C": out.append("|"); index = end; continue
                default: break
                }
            }
            out.append(char)
            index = text.index(after: index)
        }
        return out
    }
}

/// URL normalisation for keys and `repo_url`s (README, "Setup › Keys").
public enum SetupURL {
    /// The normalised URL, or nil when the text isn't `<scheme>://<authority>…` with a host.
    public static func normalize(_ input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let separator = text.range(of: "://") else { return nil }
        let scheme = text[..<separator.lowerBound].lowercased()
        guard !scheme.isEmpty,
              scheme.utf8
                  .allSatisfy({ ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == 43 || $0 == 45 || $0 == 46 })
        else { return nil }
        var rest = String(text[separator.upperBound...])
        if let hash = rest.firstIndex(of: "#") {
            rest = String(rest[..<hash])
        }
        var query = ""
        if let mark = rest.firstIndex(of: "?") {
            query = String(rest[rest.index(after: mark)...])
            rest = String(rest[..<mark])
        }
        var authority = rest
        var path = ""
        if let slash = rest.firstIndex(of: "/") {
            authority = String(rest[..<slash])
            path = String(rest[slash...])
        }
        if let at = authority.lastIndex(of: "@") {
            authority = String(authority[authority.index(after: at)...])
        }
        authority = authority.lowercased()
        var host = authority
        var port = ""
        if let colon = authority.lastIndex(of: ":"), !authority[colon...].contains("]") {
            host = String(authority[..<colon])
            port = String(authority[authority.index(after: colon)...])
        }
        guard !host.isEmpty else { return nil }
        if (scheme == "https" && port == "443") || (scheme == "http" && port == "80") || port.isEmpty {
            port = ""
        }
        while path.hasSuffix("/") {
            path.removeLast()
        }
        var out = "\(scheme)://\(host)"
        if !port.isEmpty {
            out += ":\(port)"
        }
        out += path
        if !query.isEmpty {
            out += "?\(query)"
        }
        return out
    }
}
