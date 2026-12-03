import Foundation

/// The header's facts, one per line (media-detail-v2 "Anime and TV header"); facts with no value are left out.
enum ShowFacts {
    /// `2023 · TV · 28 episodes`, the status, the main studio.
    static func anime(year: String?, format: String?, episodes: Int?, status: String?, studio: String?) -> [ShowFact] {
        var facts: [ShowFact] = []
        let first = [year, format, episodes.flatMap { $0 > 0 ? count($0, "episode") : nil }]
        if let line = joined(first) {
            facts.append(ShowFact(icon: "calendar", text: line))
        }
        if let status = status.flatMap({ AniListShowClient.humanize($0) ?? $0 }), !status.isEmpty {
            facts.append(ShowFact(icon: statusIcon(status), text: status))
        }
        if let studio, !studio.isEmpty {
            facts.append(ShowFact(icon: "paintbrush", text: studio))
        }
        return facts
    }

    // swiftlint:disable function_parameter_count
    /// `2008–2013 · TV-MA`, `5 seasons · 62 episodes`, the status, the network, the runtime.
    static func tv(
        years: String?,
        certification: String?,
        seasons: Int?,
        episodes: Int?,
        status: String?,
        network: String?,
        runtimeMinutes: Int?
    ) -> [ShowFact] {
        var facts: [ShowFact] = []
        if let line = joined([years, certification]) {
            facts.append(ShowFact(icon: "calendar", text: line))
        }
        let counts = [
            seasons.flatMap { $0 > 0 ? count($0, "season") : nil },
            episodes.flatMap { $0 > 0 ? count($0, "episode") : nil },
        ]
        if let line = joined(counts) {
            facts.append(ShowFact(icon: "play.rectangle.on.rectangle", text: line))
        }
        if let status, !status.isEmpty {
            facts.append(ShowFact(icon: statusIcon(status), text: status))
        }
        if let network, !network.isEmpty {
            facts.append(ShowFact(icon: "antenna.radiowaves.left.and.right", text: network))
        }
        if let runtimeMinutes, runtimeMinutes > 0 {
            facts.append(ShowFact(icon: "clock", text: "\(runtimeMinutes) min"))
        }
        return facts
    }

    // swiftlint:enable function_parameter_count

    /// `2021 · 2h 35m · PG-13`.
    static func movie(year: String?, runtimeMinutes: Int?, certification: String?) -> String {
        joined([year, runtimeMinutes.flatMap(hoursAndMinutes), certification]) ?? ""
    }

    /// `2h 35m`, `45m`.
    static func hoursAndMinutes(_ minutes: Int) -> String? {
        guard minutes > 0 else { return nil }
        let hours = minutes / 60
        let rest = minutes % 60
        if hours == 0 {
            return "\(rest)m"
        }
        return rest == 0 ? "\(hours)h" : "\(hours)h \(rest)m"
    }

    /// Minutes from Cinemeta's text (`148 min`, `2h 28min`).
    static func minutes(_ text: String?) -> Int? {
        guard let text = text?.lowercased() else { return nil }
        let numbers = text.split { !$0.isNumber }.compactMap { Int($0) }
        if text.contains("h"), numbers.count >= 2 {
            return numbers[0] * 60 + numbers[1]
        }
        if text.contains("h"), let hours = numbers.first {
            return hours * 60
        }
        return numbers.first.flatMap { $0 > 0 ? $0 : nil }
    }

    /// Cinemeta's `2008-2013` / `2019-` with an en dash.
    static func years(_ releaseInfo: String?, first: Int? = nil, last: Int? = nil, ended: Bool = false) -> String? {
        if let first {
            if let last, ended {
                return last == first ? String(first) : "\(first)–\(last)"
            }
            return ended ? String(first) : "\(first)–"
        }
        guard let info = releaseInfo?.trimmingCharacters(in: .whitespaces), !info.isEmpty else { return nil }
        return info.replacingOccurrences(of: "-", with: "–")
    }

    static func statusIcon(_ status: String) -> String {
        let lowered = status.lowercased()
        if lowered.contains("not yet") || lowered.contains("upcoming") || lowered.contains("planned") {
            return "hourglass"
        }
        if lowered.contains("airing") || lowered.contains("releasing") || lowered.contains("returning")
            || lowered.contains("ongoing") || lowered.contains("production") {
            return "sparkles"
        }
        if lowered.contains("finished") || lowered.contains("ended") || lowered.contains("completed")
            || lowered.contains("released") {
            return "checkmark.circle"
        }
        return "info.circle"
    }

    private static func count(_ value: Int, _ noun: String) -> String {
        "\(value) \(noun)\(value == 1 ? "" : "s")"
    }

    private static func joined(_ parts: [String?]) -> String? {
        let kept = parts.compactMap { $0?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return kept.isEmpty ? nil : kept.joined(separator: " · ")
    }
}
