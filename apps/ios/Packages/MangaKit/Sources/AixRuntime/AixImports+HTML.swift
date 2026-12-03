import Foundation
import SwiftSoup
import WasmKit

/// Child nodes or sibling nodes, as one descriptor.
final class NodeList {
    let nodes: [Node]

    init(_ nodes: [Node]) {
        self.nodes = nodes
    }
}

/// `html` result codes (`HtmlError` in aidoku-rs).
enum HTMLCode {
    static let invalidDescriptor: Int32 = -1
    static let invalidString: Int32 = -2
    static let invalidHTML: Int32 = -3
    static let invalidQuery: Int32 = -4
    static let noResult: Int32 = -5
    static let swiftSoupError: Int32 = -6
}

/// The `html` module: SwiftSoup (a port of Jsoup) behind descriptors, the same backend Aidoku
/// documents for these functions.
extension AixImports {
    static func htmlObject(_ instance: AixInstance, _ args: [Value]) -> AnyObject? {
        instance.descriptors[args.i32(0)]
    }

    static func htmlElement(_ instance: AixInstance, _ args: [Value]) -> Element? {
        instance.descriptors.get(args.i32(0), as: Element.self)
    }

    static func string(_ instance: AixInstance, _ args: [Value], at index: Int) throws -> String {
        try instance.readString(args.u32(index), count: args.int(index + 1))
    }

    /// Stores the string `value` returns as a descriptor; nil means "no result".
    static func stringResult(_ instance: AixInstance, _ value: () throws -> String?) -> [Value] {
        do {
            guard let string = try value() else { return result(HTMLCode.noResult) }
            return result(instance.descriptors.add(string: string))
        } catch {
            return result(HTMLCode.swiftSoupError)
        }
    }

    static func objectResult(_ instance: AixInstance, _ value: AnyObject?) -> [Value] {
        guard let value else { return result(HTMLCode.noResult) }
        return result(instance.descriptors.add(value))
    }

    static func htmlStatus(_ body: () throws -> Bool) -> [Value] {
        do {
            return try result(body() ? Int32(0) : HTMLCode.invalidDescriptor)
        } catch {
            return result(HTMLCode.swiftSoupError)
        }
    }

    static let html: [String: Handler] = htmlDocumentHandlers
        .merging(htmlTreeHandlers) { first, _ in first }
        .merging(htmlContentHandlers) { first, _ in first }

    // MARK: Documents

    private static let htmlDocumentHandlers: [String: Handler] = [
        "parse": { instance, args in
            let text = try string(instance, args, at: 0)
            let base = try string(instance, args, at: 2)
            guard let document = try? SwiftSoup.parse(text, base) else { return result(HTMLCode.invalidHTML) }
            return result(instance.descriptors.add(document))
        },
        "parse_fragment": { instance, args in
            let text = try string(instance, args, at: 0)
            let base = try string(instance, args, at: 2)
            guard let document = try? SwiftSoup.parseBodyFragment(text, base) else {
                return result(HTMLCode.invalidHTML)
            }
            return result(instance.descriptors.add(document))
        },
        "escape": { instance, args in
            let text = try string(instance, args, at: 0)
            let escaped = text.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
            return result(instance.descriptors.add(string: escaped))
        },
        "unescape": { instance, args in
            let text = try string(instance, args, at: 0)
            return stringResult(instance) { try Entities.unescape(text) }
        },
        "kind": { instance, args in result(kind(of: htmlObject(instance, args))) },
    ]

    private static func kind(of object: AnyObject?) -> Int32 {
        switch object {
        case is Document: 7
        case is Elements, is NodeList: 6
        case is Element: 5
        case is Comment: 4
        case is DataNode: 3
        case is TextNode: 2
        case is Node: 1
        default: 0
        }
    }

    // MARK: Navigation

    private static let htmlTreeHandlers: [String: Handler] = [
        "select": { instance, args in
            let query = try string(instance, args, at: 1)
            do {
                switch htmlObject(instance, args) {
                case let element as Element: return try objectResult(instance, element.select(query))
                case let elements as Elements: return try objectResult(instance, elements.select(query))
                default: return result(HTMLCode.invalidDescriptor)
                }
            } catch {
                return result(HTMLCode.invalidQuery)
            }
        },
        "select_first": { instance, args in
            let query = try string(instance, args, at: 1)
            do {
                switch htmlObject(instance, args) {
                case let element as Element: return try objectResult(instance, element.select(query).first())
                case let elements as Elements: return try objectResult(instance, elements.select(query).first())
                default: return result(HTMLCode.invalidDescriptor)
                }
            } catch {
                return result(HTMLCode.invalidQuery)
            }
        },
        "child_nodes": { instance, args in
            guard let node = htmlObject(instance, args) as? Node else { return result(HTMLCode.invalidDescriptor) }
            return objectResult(instance, NodeList(node.getChildNodes()))
        },
        "children": { instance, args in
            guard let element = htmlElement(instance, args) else { return result(HTMLCode.invalidDescriptor) }
            return objectResult(instance, element.children())
        },
        "parent": { instance, args in
            guard let node = htmlObject(instance, args) as? Node else { return result(HTMLCode.invalidDescriptor) }
            return objectResult(instance, node.parent())
        },
        "siblings": { instance, args in
            switch htmlObject(instance, args) {
            case let element as Element: objectResult(instance, element.siblingElements())
            case let node as Node: objectResult(instance, NodeList(node.siblingNodes()))
            default: result(HTMLCode.invalidDescriptor)
            }
        },
        "next": { instance, args in
            switch htmlObject(instance, args) {
            case let element as Element: objectResult(instance, try? element.nextElementSibling())
            case let node as Node: objectResult(instance, node.nextSibling())
            default: result(HTMLCode.invalidDescriptor)
            }
        },
        "previous": { instance, args in
            switch htmlObject(instance, args) {
            case let element as Element: objectResult(instance, try? element.previousElementSibling())
            case let node as Node: objectResult(instance, node.previousSibling())
            default: result(HTMLCode.invalidDescriptor)
            }
        },
        "first": { instance, args in
            listItem(instance, args) { $0.first }
        },
        "last": { instance, args in
            listItem(instance, args) { $0.last }
        },
        "get": { instance, args in
            let index = args.int(1)
            return listItem(instance, args) { $0.indices.contains(index) ? $0[index] : nil }
        },
        "size": { instance, args in
            switch htmlObject(instance, args) {
            case let elements as Elements: result(Int32(elements.size()))
            case let list as NodeList: result(Int32(list.nodes.count))
            default: result(HTMLCode.invalidDescriptor)
            }
        },
    ]

    private static func listItem(
        _ instance: AixInstance,
        _ args: [Value],
        pick: ([AnyObject]) -> AnyObject?
    ) -> [Value] {
        switch htmlObject(instance, args) {
        case let elements as Elements: objectResult(instance, pick(elements.array()))
        case let list as NodeList: objectResult(instance, pick(list.nodes))
        default: result(HTMLCode.invalidDescriptor)
        }
    }
}
