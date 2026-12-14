import Foundation

// MARK: - XML tree

/// A small element tree over `XMLParser`: names and attribute keys without their prefix (`dc:language` is `language`).
final class XMLTree {
    var name = ""
    var attributes: [(key: String, value: String)] = []
    var kids: [Kid] = []

    enum Kid {
        case text(String)
        case element(XMLTree)
    }

    func attr(_ key: String) -> String? {
        attributes.first { $0.key == key }?.value
    }

    func children(_ name: String) -> [XMLTree] {
        kids.compactMap {
            if case let .element(element) = $0, element.name == name {
                return element
            }
            return nil
        }
    }

    func first(_ name: String) -> XMLTree? {
        children(name).first
    }

    /// Plain text: tags dropped, block boundaries (`p`, `div`, `br`, `li`, headings) become a space, all runs of
    /// white space one space.
    var text: String {
        var out = ""
        collect(into: &out)
        return out.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static let blocks: Set<String> = [
        "p", "div", "br", "li", "ul", "ol", "blockquote", "h1", "h2", "h3", "h4", "h5", "h6",
    ]

    private func collect(into out: inout String) {
        for kid in kids {
            switch kid {
            case let .text(text):
                out += text
            case let .element(child):
                let block = Self.blocks.contains(child.name)
                if block {
                    out += " "
                }
                child.collect(into: &out)
                if block {
                    out += " "
                }
            }
        }
    }

    private static let entities = [
        "nbsp": "&#160;", "mdash": "&#8212;", "ndash": "&#8211;", "hellip": "&#8230;", "rsquo": "&#8217;",
        "lsquo": "&#8216;", "rdquo": "&#8221;", "ldquo": "&#8220;",
    ]

    static func parse(_ text: String) throws -> XMLTree {
        var source = text.drop { $0 == "\u{FEFF}" }.description
        for (name, replacement) in entities {
            source = source.replacingOccurrences(of: "&\(name);", with: replacement)
        }
        let builder = Builder()
        let parser = XMLParser(data: Data(source.utf8))
        parser.delegate = builder
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        guard parser.parse() || builder.root != nil && builder.stack.isEmpty else {
            throw Opds.Failure.invalid(parser.parserError?.localizedDescription ?? "empty document")
        }
        guard let root = builder.root else { throw Opds.Failure.invalid("empty document") }
        return root
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var root: XMLTree?
        var stack: [XMLTree] = []

        private func local(_ name: String) -> String {
            name.split(separator: ":").last.map(String.init) ?? name
        }

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String]
        ) {
            let node = XMLTree()
            node.name = local(elementName)
            node.attributes = attributeDict.map { (local($0.key), $0.value) }
            if let parent = stack.last {
                parent.kids.append(.element(node))
            } else if root == nil {
                root = node
            }
            stack.append(node)
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            _ = stack.popLast()
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            append(string)
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            append(String(bytes: CDATABlock, encoding: .utf8) ?? "")
        }

        private func append(_ text: String) {
            guard let top = stack.last else { return }
            if case let .text(existing)? = top.kids.last {
                top.kids[top.kids.count - 1] = .text(existing + text)
            } else {
                top.kids.append(.text(text))
            }
        }
    }
}
