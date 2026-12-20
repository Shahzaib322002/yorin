import MangaData
import NovelCore
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// URLs of the reader's `yorin-book://` scheme: `app/<file>` is the bundled reader and its fonts, `book/<novel>/<zip
/// path>` is a file inside an imported EPUB (images, styles, fonts).
enum NovelReaderScheme {
    static let name = "yorin-book"
    static let readerURL = URL(string: "yorin-book://app/reader.html")!

    static func bookURL(novelID: Int64, href: String) -> URL {
        var parts = URLComponents()
        parts.scheme = name
        parts.host = "book"
        let pieces = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        parts.path = "/\(novelID)/\(pieces.first ?? "")"
        if let fragment = pieces.dropFirst().first {
            parts.fragment = String(fragment)
        }
        return parts.url ?? readerURL
    }

    /// The novel and zip path a `book` URL names.
    static func parseBook(_ url: URL) -> (novelID: Int64, href: String)? {
        guard url.scheme == name, url.host == "book" else { return nil }
        let pieces = url.path.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: true)
        guard pieces.count == 2, let id = Int64(pieces[0]) else { return nil }
        return (id, String(pieces[1]))
    }

    static func mimeType(forExtension ext: String) -> String {
        switch ext.lowercased() {
        case "html", "htm": "text/html; charset=utf-8"
        case "xhtml": "application/xhtml+xml; charset=utf-8"
        case "css": "text/css; charset=utf-8"
        case "js": "application/javascript; charset=utf-8"
        case "svg": "image/svg+xml"
        case "ttf": "font/ttf"
        case "otf": "font/otf"
        case "woff": "font/woff"
        case "woff2": "font/woff2"
        default: UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream"
        }
    }
}

/// Serves the reader's files from the app bundle and an EPUB's files from the open book.
final class NovelSchemeHandler: NSObject, WKURLSchemeHandler {
    private let book: EpubBook?
    private let novelID: Int64

    init(book: EpubBook?, novelID: Int64) {
        self.book = book
        self.novelID = novelID
    }

    func webView(_: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url, let (data, mime) = resolve(url) else {
            let response = HTTPURLResponse(
                url: task.request.url ?? NovelReaderScheme.readerURL,
                statusCode: 404,
                httpVersion: "HTTP/1.1",
                headerFields: nil
            )
            if let response {
                task.didReceive(response)
            }
            task.didFinish()
            return
        }
        let response = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": mime, "Content-Length": "\(data.count)", "Cache-Control": "no-store"]
        )
        if let response {
            task.didReceive(response)
        }
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_: WKWebView, stop _: any WKURLSchemeTask) {}

    private func resolve(_ url: URL) -> (Data, String)? {
        let mime = NovelReaderScheme.mimeType(forExtension: url.pathExtension)
        switch url.host {
        case "app":
            if url.path.hasPrefix("/userfont/") {
                return NovelCustomFont.data(named: url.lastPathComponent)
            }
            let name = url.lastPathComponent
            let isFont = url.path.hasPrefix("/fonts/")
            let file = Bundle.main.url(
                forResource: name,
                withExtension: nil,
                subdirectory: isFont ? "NovelFonts" : "dist"
            )
            return file.flatMap { try? Data(contentsOf: $0) }.map { ($0, mime) }
        case "book":
            guard let (id, href) = NovelReaderScheme.parseBook(url), id == novelID else { return nil }
            return book?.resource(at: href).map { ($0, mime) }
        default:
            return nil
        }
    }
}

/// The web view. Its system text menu (Copy, Look Up, Translate, Share, Select All) stays, with "Highlight" first.
final class NovelReaderWKWebView: WKWebView {
    var onHighlight: (() -> Void)?
    var onReadAloud: (() -> Void)?

    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard builder.system == .context else { return }
        builder.insertChild(
            Self.selectionMenu(
                highlight: { [weak self] in self?.onHighlight?() },
                readAloud: { [weak self] in self?.onReadAloud?() }
            ),
            atStartOfMenu: .standardEdit
        )
    }

    /// The items the reader adds to the system's text menu, above Copy, Look Up, Translate, Share and Select All.
    static func selectionMenu(highlight: @escaping () -> Void, readAloud: @escaping () -> Void) -> UIMenu {
        UIMenu(options: .displayInline, children: [
            UIAction(title: String(localized: "Highlight"), image: UIImage(systemName: "highlighter")) { _ in
                highlight()
            },
            UIAction(
                title: String(localized: "Read aloud from here"),
                image: UIImage(systemName: "speaker.wave.2")
            ) { _ in readAloud() },
        ])
    }
}

/// Reader to host messages, and the way back: `window.novelReader.receive(json)`.
@MainActor
final class NovelReaderBridge {
    fileprivate weak var webView: WKWebView?
    var onMessage: (([String: Any]) -> Void)?

    #if DEBUG
        /// Screenshots: runs a script in the page.
        func evaluate(_ script: String) {
            webView?.evaluateJavaScript(script, completionHandler: nil)
        }
    #endif

    func send(_ message: [String: Any]) {
        guard let webView, JSONSerialization.isValidJSONObject(message),
              let data = try? JSONSerialization.data(withJSONObject: message),
              let json = String(data: data, encoding: .utf8),
              let literal = try? JSONSerialization.data(withJSONObject: json, options: .fragmentsAllowed),
              let text = String(data: literal, encoding: .utf8)
        else { return }
        webView.evaluateJavaScript("window.novelReader && window.novelReader.receive(\(text))", completionHandler: nil)
    }
}

/// The web view that hosts `reader.html`.
struct NovelWebView: UIViewRepresentable {
    let bridge: NovelReaderBridge
    let book: EpubBook?
    let novelID: Int64
    let background: Color
    var onHighlight: () -> Void = {}
    var onReadAloud: () -> Void = {}

    func makeCoordinator() -> Coordinator {
        Coordinator(bridge: bridge)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(
            NovelSchemeHandler(book: book, novelID: novelID),
            forURLScheme: NovelReaderScheme.name
        )
        configuration.userContentController.add(context.coordinator, name: "novel")
        configuration.allowsInlineMediaPlayback = true
        let view = NovelReaderWKWebView(frame: .zero, configuration: configuration)
        view.onHighlight = onHighlight
        view.onReadAloud = onReadAloud
        view.isOpaque = false
        view.scrollView.bounces = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.scrollView.showsVerticalScrollIndicator = false
        view.navigationDelegate = context.coordinator
        #if DEBUG
            view.isInspectable = true
        #endif
        bridge.webView = view
        view.load(URLRequest(url: NovelReaderScheme.readerURL))
        return view
    }

    func updateUIView(_ view: WKWebView, context _: Context) {
        (view as? NovelReaderWKWebView)?.onHighlight = onHighlight
        (view as? NovelReaderWKWebView)?.onReadAloud = onReadAloud
        let color = UIColor(background)
        view.backgroundColor = color
        view.scrollView.backgroundColor = color
    }

    static func dismantleUIView(_ view: WKWebView, coordinator _: Coordinator) {
        view.configuration.userContentController.removeScriptMessageHandler(forName: "novel")
        view.navigationDelegate = nil
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        private let bridge: NovelReaderBridge

        init(bridge: NovelReaderBridge) {
            self.bridge = bridge
        }

        func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any] else { return }
            bridge.onMessage?(body)
        }

        /// The reader never navigates; anything that tries is refused.
        func webView(
            _: WKWebView,
            decidePolicyFor action: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            let isReader = action.request.url?.absoluteString == NovelReaderScheme.readerURL.absoluteString
            decisionHandler(isReader || action.navigationType == .other ? .allow : .cancel)
        }
    }
}
