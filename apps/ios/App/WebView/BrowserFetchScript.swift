import Foundation
import SourceRuntime

/// The `fetch` a hidden browser page runs for a source's request, and how its answer is read.
enum BrowserFetchScript {
    /// The body of an async function (`callAsyncJavaScript`) with the `arguments` below. It never
    /// throws: a failure comes back as `{ ok: false, error }`. The body is read as a data URL,
    /// which turns any bytes (an image) into base64 without a slow loop in JavaScript.
    static let source = """
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), timeoutMs);
    try {
      const init = {
        method, headers, credentials: 'include', redirect: 'follow', cache: 'no-store',
        signal: controller.signal,
      };
      if (referrer) init.referrer = referrer;
      if (body !== null) init.body = Uint8Array.from(atob(body), (c) => c.charCodeAt(0));
      const response = await fetch(url, init);
      const blob = await response.blob();
      const data = await new Promise((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () => resolve(String(reader.result));
        reader.onerror = () => reject(reader.error);
        reader.readAsDataURL(blob);
      });
      const responseHeaders = {};
      response.headers.forEach((value, name) => { responseHeaders[name] = value; });
      return {
        ok: true, status: response.status, url: response.url || url, headers: responseHeaders,
        body: data.slice(data.indexOf(',') + 1),
      };
    } catch (error) {
      return { ok: false, error: error && error.name === 'AbortError' ? 'timeout' : String(error) };
    } finally {
      clearTimeout(timer);
    }
    """

    /// The script's arguments for `request`, made from a page at `pageURL`.
    static func arguments(for request: BrowserRequest, pageURL: URL) -> [String: Any] {
        let method = request.method.uppercased()
        let hasBody = method != "GET" && method != "HEAD"
        return [
            "url": request.url.absoluteString,
            "method": method,
            "headers": request.headers,
            "body": hasBody ? request.body.map { $0.base64EncodedString() } ?? NSNull() : NSNull(),
            "referrer": referrer(request.referrer, pageURL: pageURL) ?? "",
            "timeoutMs": Int(request.timeout.components.seconds * 1000),
        ]
    }

    /// `referrer` when it is on the page's origin; a page cannot send another one.
    static func referrer(_ referrer: String?, pageURL: URL) -> String? {
        guard let referrer, let url = URL(string: referrer),
              let origin = BrowserRoute.origin(of: url),
              origin == BrowserRoute.origin(of: pageURL) else { return nil }
        return referrer
    }

    /// Reads the script's answer.
    static func response(from value: Any?, request: BrowserRequest) throws -> BrowserResponse {
        guard let object = value as? [String: Any] else {
            throw BrowserTransportError.failed("no answer from the page")
        }
        guard object["ok"] as? Bool == true else {
            let error = object["error"] as? String ?? "unknown error"
            throw error == "timeout" ? BrowserTransportError.timedOut : BrowserTransportError.failed(error)
        }
        guard let status = (object["status"] as? NSNumber)?.intValue,
              let encoded = object["body"] as? String,
              let body = Data(base64Encoded: encoded) else {
            throw BrowserTransportError.failed("unreadable answer from the page")
        }
        // A cross-origin fetch the server's CORS refuses fails above; status 0 would be an
        // opaque answer, which `fetch` in `cors` mode does not give.
        guard status > 0 else { throw BrowserTransportError.failed("opaque response") }
        let headers = (object["headers"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
        let url = (object["url"] as? String).flatMap(URL.init(string:)) ?? request.url
        return BrowserResponse(status: status, url: url, headers: headers, body: body)
    }
}
