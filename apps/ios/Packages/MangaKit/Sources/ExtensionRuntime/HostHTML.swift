import Foundation
import JavaScriptCore
import SwiftSoup

/// What scripts can do with an HTML element. Named after Jsoup's `Element`, so a port keeps
/// upstream's calls: `select`, `selectFirst`, `text`, `attr("abs:href")`, `data` and so on.
/// Selectors are Jsoup's, including `:has`, `:contains`, `:containsData` and regex `[attr~=…]`,
/// because SwiftSoup is a port of Jsoup.
///
/// `className()` is not bridged (it clashes with `NSObject.className` on macOS); the SDK
/// implements it as `attr("class")`.
@objc protocol HTMLElementExports: JSExport {
    func select(_ css: String) -> [HTMLElement]
    func selectFirst(_ css: String) -> HTMLElement?
    func text() -> String
    func ownText() -> String
    func wholeText() -> String
    func html() -> String
    func outerHtml() -> String
    func attr(_ name: String) -> String
    func hasAttr(_ name: String) -> Bool
    func absUrl(_ name: String) -> String
    func tagName() -> String
    func id() -> String
    func hasClass(_ name: String) -> Bool
    func data() -> String
    func val() -> String
    func parent() -> HTMLElement?
    func children() -> [HTMLElement]
    func nextElementSibling() -> HTMLElement?
    func previousElementSibling() -> HTMLElement?
    /// The document's URL (Jsoup's `Document.location()`), on any element.
    func location() -> String
}

/// A SwiftSoup element handed to JavaScript. JavaScriptCore owns the wrapper's lifetime, so
/// elements are freed when scripts drop them. Only used on its extension's queue.
@objc final class HTMLElement: NSObject, HTMLElementExports {
    let element: Element

    init(_ element: Element) {
        self.element = element
    }

    /// Runs `body`, turning a SwiftSoup error into a JavaScript exception.
    private func attempt<T>(_ fallback: T, _ body: () throws -> T) -> T {
        do {
            return try body()
        } catch {
            let message = (error as? Exception).map { "\($0)" } ?? error.localizedDescription
            if let context = JSContext.current() {
                context.exception = JSValue(newErrorFromMessage: message, in: context)
            }
            return fallback
        }
    }

    func select(_ css: String) -> [HTMLElement] {
        attempt([]) { try element.select(css).array().map(HTMLElement.init) }
    }

    func selectFirst(_ css: String) -> HTMLElement? {
        attempt(nil) { try element.select(css).first().map(HTMLElement.init) }
    }

    func text() -> String {
        attempt("") { try element.text() }
    }

    func ownText() -> String {
        element.ownText()
    }

    func wholeText() -> String {
        attempt("") { try element.text(trimAndNormaliseWhitespace: false) }
    }

    func html() -> String {
        attempt("") { try element.html() }
    }

    func outerHtml() -> String {
        attempt("") { try element.outerHtml() }
    }

    func attr(_ name: String) -> String {
        attempt("") { try element.attr(name) }
    }

    func hasAttr(_ name: String) -> Bool {
        element.hasAttr(name)
    }

    func absUrl(_ name: String) -> String {
        attempt("") { try element.absUrl(name) }
    }

    func tagName() -> String {
        element.tagName()
    }

    func id() -> String {
        element.id()
    }

    func hasClass(_ name: String) -> Bool {
        element.hasClass(name)
    }

    func data() -> String {
        element.data()
    }

    func val() -> String {
        attempt("") { try element.val() }
    }

    func parent() -> HTMLElement? {
        element.parent().map(HTMLElement.init)
    }

    func children() -> [HTMLElement] {
        element.children().array().map(HTMLElement.init)
    }

    func nextElementSibling() -> HTMLElement? {
        attempt(nil) { try element.nextElementSibling().map(HTMLElement.init) }
    }

    func previousElementSibling() -> HTMLElement? {
        attempt(nil) { try element.previousElementSibling().map(HTMLElement.init) }
    }

    func location() -> String {
        element.ownerDocument()?.location() ?? element.getBaseUri()
    }
}
