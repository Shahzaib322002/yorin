import Foundation
import SwiftSoup
import WasmKit

/// The `html` functions that read or change content: text, attributes, markup.
extension AixImports {
    static let htmlContentHandlers: [String: Handler] = htmlReadHandlers
        .merging(htmlWriteHandlers) { first, _ in first }

    private static let htmlReadHandlers: [String: Handler] = [
        "text": { instance, args in
            switch htmlObject(instance, args) {
            case let element as Element: stringResult(instance) { try element.text() }
            case let elements as Elements: stringResult(instance) { try elements.text() }
            case let node as TextNode: stringResult(instance) { node.text() }
            default: result(HTMLCode.invalidDescriptor)
            }
        },
        "untrimmed_text": { instance, args in
            switch htmlObject(instance, args) {
            case let element as Element: stringResult(instance) { try element.text(trimAndNormaliseWhitespace: false) }
            case let elements as Elements: stringResult(instance) {
                    try elements.text(trimAndNormaliseWhitespace: false)
                }
            case let node as TextNode: stringResult(instance) { node.getWholeText() }
            default: result(HTMLCode.invalidDescriptor)
            }
        },
        "own_text": { instance, args in
            guard let element = htmlElement(instance, args) else { return result(HTMLCode.invalidDescriptor) }
            return stringResult(instance) { element.ownText() }
        },
        "data": { instance, args in
            switch htmlObject(instance, args) {
            case let element as Element: stringResult(instance) { element.data() }
            case let node as DataNode: stringResult(instance) { node.getWholeData() }
            case let node as Comment: stringResult(instance) { node.getData() }
            default: result(HTMLCode.invalidDescriptor)
            }
        },
        "html": { instance, args in
            switch htmlObject(instance, args) {
            case let element as Element: stringResult(instance) { try element.html() }
            case let elements as Elements: stringResult(instance) { try elements.html() }
            default: result(HTMLCode.invalidDescriptor)
            }
        },
        "outer_html": { instance, args in
            switch htmlObject(instance, args) {
            case let elements as Elements: stringResult(instance) { try elements.outerHtml() }
            case let node as Node: stringResult(instance) { try node.outerHtml() }
            default: result(HTMLCode.invalidDescriptor)
            }
        },
        "attr": { instance, args in
            let name = try string(instance, args, at: 1)
            switch htmlObject(instance, args) {
            case let elements as Elements: return stringResult(instance) { try elements.attr(name) }
            case let node as Node: return stringResult(instance) { try node.attr(name) }
            default: return result(HTMLCode.invalidDescriptor)
            }
        },
        "has_attr": { instance, args in
            let name = try string(instance, args, at: 1)
            switch htmlObject(instance, args) {
            case let elements as Elements: return result(elements.hasAttr(name))
            case let node as Node: return result(node.hasAttr(name))
            default: return result(false)
            }
        },
        "base_uri": { instance, args in
            guard let node = htmlObject(instance, args) as? Node else { return result(HTMLCode.invalidDescriptor) }
            return stringResult(instance) { node.getBaseUri() }
        },
        "id": { instance, args in
            guard let element = htmlElement(instance, args) else { return result(HTMLCode.invalidDescriptor) }
            return stringResult(instance) { element.id() }
        },
        "tag_name": { instance, args in
            guard let element = htmlElement(instance, args) else { return result(HTMLCode.invalidDescriptor) }
            return stringResult(instance) { element.tagName() }
        },
        "class_name": { instance, args in
            guard let element = htmlElement(instance, args) else { return result(HTMLCode.invalidDescriptor) }
            return stringResult(instance) { try element.className() }
        },
        "has_class": { instance, args in
            let name = try string(instance, args, at: 1)
            return result(htmlElement(instance, args)?.hasClass(name) ?? false)
        },
    ]

    private static let htmlWriteHandlers: [String: Handler] = [
        "set_attr": { instance, args in
            let name = try string(instance, args, at: 1)
            let value = try string(instance, args, at: 3)
            let node = htmlObject(instance, args) as? Node
            return htmlStatus { try node.map { _ = try $0.attr(name, value) } != nil }
        },
        "remove_attr": { instance, args in
            let name = try string(instance, args, at: 1)
            let node = htmlObject(instance, args) as? Node
            return htmlStatus { try node.map { _ = try $0.removeAttr(name) } != nil }
        },
        "set_text": { instance, args in
            let text = try string(instance, args, at: 1)
            let element = htmlElement(instance, args)
            return htmlStatus { try element.map { _ = try $0.text(text) } != nil }
        },
        "set_html": { instance, args in
            let markup = try string(instance, args, at: 1)
            let element = htmlElement(instance, args)
            return htmlStatus { try element.map { _ = try $0.html(markup) } != nil }
        },
        "prepend": { instance, args in
            let markup = try string(instance, args, at: 1)
            let element = htmlElement(instance, args)
            return htmlStatus { try element.map { _ = try $0.prepend(markup) } != nil }
        },
        "append": { instance, args in
            let markup = try string(instance, args, at: 1)
            let element = htmlElement(instance, args)
            return htmlStatus { try element.map { _ = try $0.append(markup) } != nil }
        },
        "add_class": { instance, args in
            let name = try string(instance, args, at: 1)
            let element = htmlElement(instance, args)
            return htmlStatus { try element.map { _ = try $0.addClass(name) } != nil }
        },
        "remove_class": { instance, args in
            let name = try string(instance, args, at: 1)
            let element = htmlElement(instance, args)
            return htmlStatus { try element.map { _ = try $0.removeClass(name) } != nil }
        },
        "remove": { instance, args in
            switch htmlObject(instance, args) {
            case let elements as Elements: htmlStatus { _ = try elements.remove()
                    return true
                }
            case let node as Node: htmlStatus { try node.remove()
                    return true
                }
            default: result(HTMLCode.invalidDescriptor)
            }
        },
    ]
}
