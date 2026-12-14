import Foundation

/// The stylesheets of an EPUB chapter, for the reader's `publisherStyles` (`open.css`): the files its `<link
/// rel="stylesheet">` tags name and its `<style>` blocks, in document order. The reader cuts the text down to element
/// selectors and typographic properties itself.
extension EpubBook {
    /// The zip paths of the linked stylesheets and the inline style texts of `html`, in document order.
    enum StyleSource: Equatable {
        case file(String)
        case inline(String)
    }

    static func styleSources(in html: String) -> [StyleSource] {
        let pattern = #"<link\b[^>]*>|<style\b[^>]*>(.*?)</style\s*>"#
        let options: NSRegularExpression.Options = [.caseInsensitive, .dotMatchesLineSeparators]
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options)
        else { return [] }
        let text = html as NSString
        var out: [StyleSource] = []
        for match in regex.matches(in: html, range: NSRange(location: 0, length: text.length)) {
            let tag = text.substring(with: match.range)
            if tag.lowercased().hasPrefix("<link") {
                guard attribute("rel", in: tag)?.lowercased().split(separator: " ").contains("stylesheet") == true,
                      let href = attribute("href", in: tag), !href.isEmpty else { continue }
                out.append(.file(href))
            } else if match.range(at: 1).location != NSNotFound {
                out.append(.inline(text.substring(with: match.range(at: 1))))
            }
        }
        return out
    }

    private static func attribute(_ name: String, in tag: String) -> String? {
        let pattern = #"\b"# + name + #"\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        let text = tag as NSString
        let whole = NSRange(location: 0, length: text.length)
        guard let match = regex.firstMatch(in: tag, range: whole) else { return nil }
        for group in 1 ... 3 where match.range(at: group).location != NSNotFound {
            return text.substring(with: match.range(at: group))
        }
        return nil
    }

    /// The book's CSS that applies to the chapter at zip path `chapterHref` with source `html`.
    public func css(forChapterAt chapterHref: String, html: String) -> String {
        Self.styleSources(in: html).compactMap { source -> String? in
            switch source {
            case let .inline(text):
                return text
            case let .file(href):
                let path = Self.resolve(href, against: chapterHref, keepFragment: false)
                return resource(at: path).flatMap { String(data: $0, encoding: .utf8) }
            }
        }.joined(separator: "\n")
    }
}
