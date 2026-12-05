import Foundation
import JavaScriptCore
import SwiftSoup

/// The HTML half of the Nuvio bridge, behind the prelude's cheerio subset: documents and node ids (as the desktop's
/// `yorin-html`), over SwiftSoup (Jsoup selectors). Only touched on its run's queue.
final class NuvioDocuments: @unchecked Sendable {
    private struct Doc {
        var nodes: [Element]
        var ids: [ObjectIdentifier: Int]
    }

    private let limit: Int
    private var docs: [Int: Doc] = [:]
    private var next = 0

    init(limit: Int) {
        self.limit = limit
    }

    func clear() {
        docs = [:]
    }

    /// The node id of `element` in document `d`, adding it the first time.
    private func id(_ element: Element, in d: Int) -> Int {
        let key = ObjectIdentifier(element)
        if let known = docs[d]?.ids[key] {
            return known
        }
        let id = docs[d]?.nodes.count ?? 0
        docs[d]?.nodes.append(element)
        docs[d]?.ids[key] = id
        return id
    }

    private func element(_ d: Int, _ n: Int) -> Element? {
        guard let doc = docs[d] else {
            NuvioRun.throwJS("This HTML document is no longer available")
            return nil
        }
        return n >= 0 && n < doc.nodes.count ? doc.nodes[n] : nil
    }

    func parse(_ html: String) -> Int? {
        guard docs.count < limit else {
            NuvioRun.throwJS("too many HTML documents in one run")
            return nil
        }
        let document: Document
        do {
            document = try SwiftSoup.parse(html)
        } catch {
            NuvioRun.throwJS("The HTML could not be read")
            return nil
        }
        next += 1
        docs[next] = Doc(nodes: [document], ids: [ObjectIdentifier(document): 0])
        return next
    }

    func select(_ d: Int, _ n: Int, _ css: String) -> [Int] {
        guard let element = element(d, n) else { return [] }
        do {
            return try element.select(css).array().map { id($0, in: d) }
        } catch {
            NuvioRun.throwJS((error as? Exception).map { "\($0)" } ?? "Invalid selector: \(css)")
            return []
        }
    }

    func text(_ d: Int, _ n: Int) -> String {
        (try? element(d, n)?.text()) ?? ""
    }

    func html(_ d: Int, _ n: Int) -> String {
        (try? element(d, n)?.html()) ?? ""
    }

    func outerHtml(_ d: Int, _ n: Int) -> String {
        guard let element = element(d, n) else { return "" }
        if let document = element as? Document {
            return (try? document.html()) ?? ""
        }
        return (try? element.outerHtml()) ?? ""
    }

    func attr(_ d: Int, _ n: Int, _ name: String) -> String? {
        guard let element = element(d, n), element.hasAttr(name) else { return nil }
        return try? element.attr(name)
    }

    func attributes(_ d: Int, _ n: Int) -> [[String]] {
        guard let element = element(d, n), let attributes = element.getAttributes() else { return [] }
        return attributes.asList().map { [$0.getKey(), $0.getValue()] }
    }

    func tagName(_ d: Int, _ n: Int) -> String {
        element(d, n)?.tagName() ?? ""
    }

    func data(_ d: Int, _ n: Int) -> String {
        element(d, n)?.data() ?? ""
    }

    func val(_ d: Int, _ n: Int) -> String {
        guard let element = element(d, n) else { return "" }
        if element.tagName() == "textarea" {
            return (try? element.text()) ?? ""
        }
        return (try? element.attr("value")) ?? ""
    }

    func parent(_ d: Int, _ n: Int) -> Int {
        guard let parent = element(d, n)?.parent() else { return -1 }
        return id(parent, in: d)
    }

    func children(_ d: Int, _ n: Int) -> [Int] {
        element(d, n)?.children().array().map { id($0, in: d) } ?? []
    }

    func nextSibling(_ d: Int, _ n: Int) -> Int {
        guard let sibling = try? element(d, n)?.nextElementSibling() else { return -1 }
        return id(sibling, in: d)
    }

    func previousSibling(_ d: Int, _ n: Int) -> Int {
        guard let sibling = try? element(d, n)?.previousElementSibling() else { return -1 }
        return id(sibling, in: d)
    }

    /// Adds `parseHtml`, `select`, `text`, `html`, `outerHtml`, `attr`, `attributes`, `tagName`, `data`, `val`,
    /// `parent`, `children`, `next`, `prev` and `root` to the bridge object.
    func install(on native: JSValue) {
        let parseHtml: @convention(block) (String) -> Any = { [weak self] html in
            self?.parse(html) ?? NSNull()
        }
        let select: @convention(block) (Int, Int, String) -> [Int] = { [weak self] d, n, css in
            self?.select(d, n, css) ?? []
        }
        let text: @convention(block) (Int, Int) -> String = { [weak self] d, n in self?.text(d, n) ?? "" }
        let html: @convention(block) (Int, Int) -> String = { [weak self] d, n in self?.html(d, n) ?? "" }
        let outer: @convention(block) (Int, Int) -> String = { [weak self] d, n in self?.outerHtml(d, n) ?? "" }
        let attr: @convention(block) (Int, Int, String) -> Any = { [weak self] d, n, name in
            self?.attr(d, n, name) ?? NSNull()
        }
        let attributes: @convention(block) (Int, Int) -> [[String]] = { [weak self] d, n in
            self?.attributes(d, n) ?? []
        }
        let tagName: @convention(block) (Int, Int) -> String = { [weak self] d, n in self?.tagName(d, n) ?? "" }
        let data: @convention(block) (Int, Int) -> String = { [weak self] d, n in self?.data(d, n) ?? "" }
        let val: @convention(block) (Int, Int) -> String = { [weak self] d, n in self?.val(d, n) ?? "" }
        let parent: @convention(block) (Int, Int) -> Int = { [weak self] d, n in self?.parent(d, n) ?? -1 }
        let children: @convention(block) (Int, Int) -> [Int] = { [weak self] d, n in self?.children(d, n) ?? [] }
        let next: @convention(block) (Int, Int) -> Int = { [weak self] d, n in self?.nextSibling(d, n) ?? -1 }
        let prev: @convention(block) (Int, Int) -> Int = { [weak self] d, n in self?.previousSibling(d, n) ?? -1 }
        let root: @convention(block) (Int, Int) -> Int = { _, _ in 0 }
        let members: [String: Any] = [
            "parseHtml": parseHtml, "select": select, "text": text, "html": html, "outerHtml": outer, "attr": attr,
            "attributes": attributes, "tagName": tagName, "data": data, "val": val, "parent": parent,
            "children": children, "next": next, "prev": prev, "root": root,
        ]
        for (name, function) in members {
            native.setObject(function, forKeyedSubscript: name as NSString)
        }
    }
}

/// `URL` parsing for the prelude's `URL` class: the parts as JSON, WHATWG-style for http(s) (lower-case scheme and
/// host, default ports dropped, an empty path read as `/`).
enum NuvioURL {
    static func parse(_ href: String, base: String?) -> String? {
        let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved: URL?
        if let base, !base.isEmpty {
            guard let baseURL = URL(string: base), baseURL.scheme != nil else { return nil }
            resolved = URL(string: trimmed, relativeTo: baseURL)?.absoluteURL
        } else {
            resolved = URL(string: trimmed)
        }
        guard let url = resolved, var components = URLComponents(url: url, resolvingAgainstBaseURL: true),
              let scheme = components.scheme?.lowercased() else { return nil }
        components.scheme = scheme
        if let host = components.host {
            components.host = host.lowercased()
        }
        let special = ["http", "https", "ws", "wss", "ftp"].contains(scheme)
        if special, components.host?.isEmpty ?? true {
            return nil
        }
        if (scheme == "http" && components.port == 80) || (scheme == "https" && components.port == 443) {
            components.port = nil
        }
        if special, components.percentEncodedPath.isEmpty {
            components.percentEncodedPath = "/"
        }
        guard let href = components.string else { return nil }
        let host = components.host ?? ""
        let port = components.port.map(String.init) ?? ""
        let origin = special ? "\(scheme)://\(host)\(port.isEmpty ? "" : ":\(port)")" : "null"
        let parts: [String: String] = [
            "href": href,
            "protocol": "\(scheme):",
            "username": components.percentEncodedUser ?? "",
            "password": components.percentEncodedPassword ?? "",
            "hostname": host,
            "port": port,
            "pathname": components.percentEncodedPath,
            "search": components.percentEncodedQuery.map { $0.isEmpty ? "" : "?\($0)" } ?? "",
            "hash": components.percentEncodedFragment.map { $0.isEmpty ? "" : "#\($0)" } ?? "",
            "origin": origin,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: parts) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
