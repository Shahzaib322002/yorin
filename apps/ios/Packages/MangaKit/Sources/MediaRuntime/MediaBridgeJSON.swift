import Foundation

/// The bridge's JSON replies to `__mediaHost.http`.
enum MediaBridgeJSON {
    /// `{status, statusText, url, headers, setCookie, body}`, the body as text (by its charset,
    /// UTF-8 by default) or Base64.
    static func response(_ exchange: MediaHTTPExchange, responseType: String) -> String {
        let body = responseType == "base64"
            ? exchange.body.base64EncodedString()
            : decodeText(exchange.body, contentType: exchange.headers["content-type"])
        return JSONValue.object([
            "status": .number(Double(exchange.status)),
            "statusText": .string(exchange.statusText),
            "url": .string(exchange.url),
            "headers": .object(exchange.headers.mapValues(JSONValue.string)),
            "setCookie": .array(exchange.setCookie.map(JSONValue.string)),
            "body": .string(body),
        ]).jsonString
    }

    /// The error string handed to the script for a transport failure.
    static func message(for error: any Error) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut: return "timeout: \(urlError.localizedDescription)"
            case .cancelled: return "cancelled"
            default: return urlError.localizedDescription
            }
        }
        if let refused = error as? MediaNetworkGuard.Refused {
            return "refused: \(refused.reason)"
        }
        return (error as? LocalizedError)?.errorDescription ?? String(describing: error)
    }

    /// Decodes a body with the `charset` of its Content-Type, else UTF-8, else Latin-1.
    static func decodeText(_ data: Data, contentType: String?) -> String {
        if let charset = charset(in: contentType) {
            let cfEncoding = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
            if cfEncoding != kCFStringEncodingInvalidId {
                let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEncoding))
                if let text = String(data: data, encoding: encoding) {
                    return text
                }
            }
        }
        if let text = String(data: data, encoding: .utf8) {
            return text
        }
        // Latin-1 maps every byte, so this never fails.
        return String(bytes: data, encoding: .isoLatin1) ?? ""
    }

    private static func charset(in contentType: String?) -> String? {
        guard let contentType else { return nil }
        for parameter in contentType.split(separator: ";").dropFirst() {
            let pair = parameter.split(separator: "=", maxSplits: 1).map {
                $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            }
            if pair.count == 2, pair[0].lowercased() == "charset", !pair[1].isEmpty {
                return pair[1]
            }
        }
        return nil
    }
}
