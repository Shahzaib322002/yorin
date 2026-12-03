import Foundation

extension HTTPClient {
    /// Sends `prepared` (default headers already added) from inside the in-app browser.
    ///
    /// - Returns: the response, or nil when the browser could not make the request at all (the
    ///   caller then goes direct).
    /// - Throws: `HTTPError.challenge` when the browser is challenged too: its clearance is gone,
    ///   and the user has to pass the check in the WebView again.
    func sendInBrowser(_ prepared: URLRequest) async throws -> (Data, HTTPURLResponse)? {
        guard let transport = browserTransport, let url = prepared.url,
              let request = BrowserRoute.request(for: prepared, site: site, userAgents: browserUserAgents)
        else { return nil }
        let host = url.host ?? ""
        do {
            let response = try await transport.send(request)
            guard let http = response.httpResponse else { throw BrowserTransportError.failed("unreadable response") }
            if CloudflareChallenge.isChallenge(http) {
                ChallengeNotes.shared.recordBrowserFetch(host: host, outcome: "challenged in the browser too")
                throw HTTPError.challenge(url: url)
            }
            ChallengeNotes.shared.recordBrowserFetch(host: host, outcome: nil)
            return (response.body, http)
        } catch BrowserTransportError.challenge {
            ChallengeNotes.shared.recordBrowserFetch(host: host, outcome: "the browser's page is challenged")
            throw HTTPError.challenge(url: url)
        } catch let error as BrowserTransportError {
            ChallengeNotes.shared.recordBrowserFetch(host: host, outcome: error.localizedDescription)
            return nil
        }
    }
}
