import Foundation
import SourceRuntime

public extension NovelBrowserMode {
    /// Whether a native answer is a check page that is not a Cloudflare one (desktop: `is_check_page`): a 403/429/503
    /// with a check header or marker, or (403/503 only) any web page, so protections other than Cloudflare count too.
    /// Used only right after the user passed a check, to tell "the cookie did not carry over" from a plain answer.
    static func isCheckPage(status: Int, headers: [String: String], body: Data) -> Bool {
        guard [403, 429, 503].contains(status) else { return false }
        let header = { (name: String) in
            headers.first { $0.key.lowercased() == name }?.value.lowercased()
        }
        if let mitigated = header("cf-mitigated"), !mitigated.isEmpty {
            return true
        }
        if CloudflareChallenge.isBlockPage(headers: headers, body: body) {
            return false
        }
        let head = (String(bytes: body.prefix(4000), encoding: .utf8) ?? "").lowercased()
        let marks = [
            "just a moment", "cf-chl", "challenge-platform", "attention required", "captcha", "ddos-guard",
            "enable javascript and cookies",
        ]
        if marks.contains(where: head.contains) || (header("server")?.contains("cloudflare") == true && status != 429) {
            return true
        }
        if status == 429 {
            return false
        }
        let trimmed = head.drop { $0.isWhitespace }
        return header("content-type")?.contains("text/html") == true
            || trimmed.hasPrefix("<!doctype html") || trimmed.hasPrefix("<html")
    }
}
