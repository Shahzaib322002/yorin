import Foundation

/// The health sentence on a Sources row. It reads the existing source-health data (`SourceHealthMonitor`, a
/// source that failed to load, an add-on that needs its link); nothing new is measured.
struct SourceHealthLine: Hashable {
    enum Tone: Hashable {
        /// Working.
        case ok
        /// An update is ready.
        case update
        /// Slow lately, unverified, needs a link.
        case warn
        /// Not loading, can't be reached.
        case bad
        /// Nothing known yet.
        case quiet
    }

    enum Action: Hashable {
        case retry
        case openSite
        case addLink
        case signIn
        case update

        var title: String {
            switch self {
            case .retry: "Retry"
            case .openSite: "Open site"
            case .addLink: "Add link"
            case .signIn: "Sign in"
            case .update: "Update"
            }
        }
    }

    var text: String
    var tone: Tone
    var action: Action?

    static let none = SourceHealthLine(text: "", tone: .quiet, action: nil)
}

enum SourceHealthWords {
    /// What is known about one source or server.
    struct Facts {
        var status: SourceHealthStatus = .unknown
        /// "HTTP 503 · Library update", from `SourceHealthLogic.errorSummary`.
        var reason: String?
        var hasUpdate = false
        /// Installed but not loadable, with why.
        var brokenReason: String?
        /// From a repo Yorin does not check.
        var unverified = false
        /// An add-on that needs its private link on this device.
        var needsLink = false
        /// A server that did not answer.
        var unreachable = false
        /// A server that needs signing in again.
        var signedOut = false
    }

    /// Working, Update ready, Not loading (with the reason and an action such as Open site), Slow lately, Can't reach
    /// it · Retry, Needs its private link · Add link, Unverified repo. The most pressing one wins.
    static func line(_ facts: Facts) -> SourceHealthLine {
        if facts.needsLink {
            return SourceHealthLine(text: "Needs its private link on this device", tone: .warn, action: .addLink)
        }
        if let reason = facts.brokenReason {
            return SourceHealthLine(text: "Not loading · \(reason)", tone: .bad, action: .retry)
        }
        if facts.unreachable {
            return SourceHealthLine(text: "Can't reach it", tone: .bad, action: .retry)
        }
        if facts.signedOut {
            return SourceHealthLine(text: "Signed out", tone: .warn, action: .signIn)
        }
        switch facts.status {
        case .needsCloudflare:
            return SourceHealthLine(
                text: "Not loading · The site asked for a check. Open it once to pass.",
                tone: .bad,
                action: .openSite
            )
        case .failing, .dead:
            let why = facts.reason ?? (facts.status == .dead ? "Failing for over a week" : "It stopped answering")
            return SourceHealthLine(text: "Not loading · \(why)", tone: .bad, action: .retry)
        default:
            break
        }
        if facts.hasUpdate {
            return SourceHealthLine(text: "Update ready", tone: .update, action: .update)
        }
        if facts.status == .degraded {
            return SourceHealthLine(text: "Slow lately", tone: .warn, action: nil)
        }
        if facts.unverified {
            return SourceHealthLine(text: "Unverified repo", tone: .warn, action: nil)
        }
        return facts.status == .healthy
            ? SourceHealthLine(text: "Working", tone: .ok, action: nil)
            : .none
    }

    /// "Nothing is wrong, N need you": the page's subtitle, "23 installed · all working but 1".
    static func summary(installed: Int, problems: Int) -> String {
        guard installed > 0 else { return "Nothing installed yet" }
        let base = "\(installed) installed"
        switch problems {
        case 0: return base
        case 1: return base + " · all working but 1"
        default: return base + " · \(problems) need a look"
        }
    }
}
