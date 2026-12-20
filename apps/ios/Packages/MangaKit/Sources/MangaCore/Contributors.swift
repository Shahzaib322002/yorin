import Foundation

/// One person on the Contributors page (`contracts/contributors.json`, `docs/contributors.md`).
public struct Contributor: Equatable, Sendable, Identifiable {
    public enum Platform: String, Sendable { case github, reddit, discord, other }

    public struct Contribution: Equatable, Sendable {
        public var text: String
        /// A feature id (for example `discord-presence`) so a screen can find its credit.
        public var feature: String?
        /// `code` or `idea`; missing means `idea`.
        public var kind: String?
    }

    public var id: String
    public var name: String
    public var handle: String
    public var platform: Platform
    public var url: URL?
    public var avatar: URL?
    public var since: String
    public var contributions: [Contribution]

    /// Code group when any contribution has `kind: "code"`; a missing or other kind counts as an idea.
    public var isCode: Bool {
        contributions.contains { $0.kind == "code" }
    }
}

public struct ContributorGroups: Equatable, Sendable {
    public var code: [Contributor]
    public var ideas: [Contributor]
    public var isEmpty: Bool {
        code.isEmpty && ideas.isEmpty
    }
}

public enum Contributors {
    /// Parses the file; nil unless it is JSON with `version: 1`. Unknown platforms become `other`; entries without
    /// `id` or `name` are dropped.
    public static func parse(_ data: Data) -> [Contributor]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["version"] as? Int) == 1,
              let list = root["contributors"] as? [[String: Any]] else { return nil }
        return list.compactMap { entry in
            guard let id = nonEmpty(entry["id"]), let name = nonEmpty(entry["name"]) else { return nil }
            let contributions = (entry["contributions"] as? [[String: Any]] ?? [])
                .compactMap { item -> Contributor.Contribution? in
                    guard let text = nonEmpty(item["text"]) else { return nil }
                    return .init(text: text, feature: nonEmpty(item["feature"]), kind: nonEmpty(item["kind"]))
                }
            return Contributor(
                id: id,
                name: name,
                handle: nonEmpty(entry["handle"]) ?? name,
                platform: (entry["platform"] as? String).flatMap(Contributor.Platform.init) ?? .other,
                url: nonEmpty(entry["url"]).flatMap(webURL),
                avatar: nonEmpty(entry["avatar"]).flatMap(webURL),
                since: (entry["since"] as? String) ?? "",
                contributions: contributions
            )
        }
    }

    /// Code first, then Ideas and reports; oldest `since` first in each (ties keep file order).
    public static func group(_ people: [Contributor]) -> ContributorGroups {
        func sorted(_ list: [Contributor]) -> [Contributor] {
            list.enumerated()
                .sorted { ($0.element.since, $0.offset) < ($1.element.since, $1.offset) }
                .map(\.element)
        }
        return ContributorGroups(
            code: sorted(people.filter(\.isCode)),
            ideas: sorted(people.filter { !$0.isCode })
        )
    }

    /// The entry thanked for a feature, if any.
    public static func credit(for feature: String, in people: [Contributor]) -> Contributor? {
        people.first { $0.contributions.contains { $0.feature == feature } }
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        return text
    }

    private static func webURL(_ text: String) -> URL? {
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()) else { return nil }
        return url
    }
}
