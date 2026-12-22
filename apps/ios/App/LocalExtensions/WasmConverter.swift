import Darwin
import Foundation
import os
import UIKit
import WebKit

// The engine's extension converter (Android dex to JVM jar) built as WebAssembly (TeaVM Wasm GC), run in one hidden
// WKWebView that lives as long as the app. The engine calls it first through `ExternalConverter.convert`
// (YorinJVM.m, registered natives); a conversion that fails or times out answers nil and the engine converts with
// its own converter. The wasm (converter.wasm, converter.wasm-runtime.js, host-table.txt) is the `wasm/` folder of
// the extension runtime, next to `home/` and `jars/`; a runtime without it leaves the engine converting by itself.
// Without WebAssembly (Lockdown Mode) the page fails at once and the converter stays off. Log lines: WASMCONV.

func wasmLog(_ message: String) {
    NSLog("WASMCONV %@", message)
    print("WASMCONV \(message)")
    fflush(stdout)
}

@MainActor
final class WasmConverter: NSObject, WKNavigationDelegate, WKURLSchemeHandler {
    static let shared = WasmConverter()
    /// Budget for dex2jar's analysis (statements x locals of a method); 1M is what the iPhone's web view holds.
    static let cells = 1_000_000
    /// A web view is replaced after this many conversions, so wasm memory the page kept is returned.
    private static let conversionsPerView = 8

    private var webView: WKWebView?
    private var loaded: CheckedContinuation<Bool, Never>?
    private var input = Data()
    private var postedJar: Data?
    private var conversions = 0
    private var generation = 0
    private var terminated = false

    /// The runtime's `wasm/` folder, when it holds the converter.
    nonisolated static func folder(in wasm: URL) -> URL? {
        FileManager.default.fileExists(atPath: wasm.appendingPathComponent("converter.wasm").path) ? wasm : nil
    }

    private struct Shared {
        var dir: URL?
        var unsupported = false
    }

    private nonisolated static let state = OSAllocatedUnfairLock(initialState: Shared())

    nonisolated static var bundleDir: URL? {
        state.withLock { $0.dir }
    }

    /// One conversion at a time, across the engine's threads.
    private nonisolated static let one = DispatchSemaphore(value: 1)

    /// Gives the VM the converter, when the runtime has the wasm (called before the VM starts).
    nonisolated static func install(wasm: URL?) {
        guard let wasm, let dir = folder(in: wasm) else {
            wasmLog("the runtime has no wasm folder; the engine converts by itself")
            return
        }
        state.withLock { $0.dir = dir }
        guard let set = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "yorin_jvm_set_converter") else { return }
        typealias Convert = @convention(c) (
            UnsafePointer<UInt8>?, Int, UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?,
            UnsafeMutablePointer<Int>?
        ) -> Int32
        typealias SetFunction = @convention(c) (Convert?) -> Void
        let function: Convert = { bytes, count, out, outCount in
            guard let bytes, let out, let outCount else { return 1 }
            let jar = WasmConverter.convertBlocking(Data(bytes: bytes, count: count))
            guard let jar, !jar.isEmpty, let memory = malloc(jar.count) else { return 1 }
            jar.copyBytes(to: memory.assumingMemoryBound(to: UInt8.self), count: jar.count)
            out.pointee = memory.assumingMemoryBound(to: UInt8.self)
            outCount.pointee = jar.count
            return 0
        }
        unsafeBitCast(set, to: SetFunction.self)(function)
        wasmLog("converter offered to the engine")
    }

    /// Called on an engine thread: blocks until the web view is done, or 180 s. Never the main thread.
    nonisolated static func convertBlocking(_ cs3: Data) -> Data? {
        if Thread.isMainThread {
            wasmLog("refused on the main thread")
            return nil
        }
        if state.withLock({ $0.unsupported }) {
            return nil
        }
        one.wait()
        defer { one.signal() }
        let began = Date()
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var jar: Data?
        nonisolated(unsafe) var why: String?
        Task { @MainActor in
            let answer = await shared.convert(cs3)
            jar = answer.jar
            why = answer.why
            done.signal()
        }
        if done.wait(timeout: .now() + 180) == .timedOut {
            Task { @MainActor in shared.abandon() }
            wasmLog("timed out after 180 s (\(cs3.count / 1024) KB in)")
            return nil
        }
        let ms = Int(Date().timeIntervalSince(began) * 1000)
        if let jar {
            wasmLog("converted \(cs3.count / 1024) KB to \(jar.count / 1024) KB jar in \(ms) ms")
        } else {
            wasmLog("failed after \(ms) ms: \(why ?? "unknown")")
            if why?.contains("no WebAssembly") == true {
                state.withLock { $0.unsupported = true }
            }
        }
        return jar
    }

    // MARK: Web view

    /// Drops the web view (a timeout, or a dead web content process); the next conversion makes a new one.
    func abandon() {
        webView?.configuration.userContentController.removeAllScriptMessageHandlers()
        webView?.removeFromSuperview()
        webView = nil
        generation += 1
        loaded?.resume(returning: false)
        loaded = nil
    }

    private func makeView() async -> WKWebView? {
        if let webView, conversions < Self.conversionsPerView, !terminated {
            return webView
        }
        if webView !=
            nil {
            wasmLog("replacing the web view (conversions \(conversions), terminated \(terminated))")
        }
        abandon()
        terminated = false
        conversions = 0
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(self, forURLScheme: "yorin-wasm")
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: configuration)
        view.navigationDelegate = self
        view.isHidden = true
        // In the key window (invisible), so iOS doesn't suspend it as a background page.
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first { $0.isKeyWindow }
        if let window {
            window.addSubview(view)
        } else {
            wasmLog("no key window yet; the web view is not attached")
        }
        webView = view
        let ok = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            loaded = continuation
            view.load(URLRequest(url: URL(string: "yorin-wasm://converter/index.html")!))
        }
        return ok ? view : nil
    }

    func convert(_ cs3: Data) async -> (jar: Data?, why: String?) {
        guard let view = await makeView() else { return (nil, "the page did not load") }
        let started = generation
        input = cs3
        postedJar = nil
        do {
            let metrics = try await view.callAsyncJavaScript(
                "return await window.yorinConvert(cells)",
                arguments: ["cells": Self.cells],
                in: nil,
                contentWorld: .page
            )
            conversions += 1
            input = Data()
            guard let jar = postedJar else { return (nil, "the jar did not arrive") }
            postedJar = nil
            wasmLog("page \(metrics ?? "")")
            return (jar, nil)
        } catch {
            input = Data()
            if generation == started {
                abandon()
            }
            return (nil, error.localizedDescription)
        }
    }

    // MARK: WKNavigationDelegate

    func webView(_: WKWebView, didFinish _: WKNavigation!) {
        loaded?.resume(returning: true)
        loaded = nil
    }

    func webView(_: WKWebView, didFail _: WKNavigation!, withError error: Error) {
        wasmLog("page failed: \(error.localizedDescription)")
        loaded?.resume(returning: false)
        loaded = nil
    }

    func webViewWebContentProcessDidTerminate(_: WKWebView) {
        wasmLog("the web content process was terminated")
        terminated = true
        loaded?.resume(returning: false)
        loaded = nil
    }

    // MARK: WKURLSchemeHandler

    func webView(_: WKWebView, start task: any WKURLSchemeTask) {
        let request = task.request
        guard let url = request.url else { return }
        if request.httpMethod == "POST", url.path == "/result" {
            let body = Self.body(of: request)
            if body.isEmpty {
                reply(task, status: 409, data: Data(), type: "text/plain")
            } else {
                postedJar = body
                reply(task, status: 200, data: Data(), type: "text/plain")
            }
            return
        }
        var type = "application/octet-stream"
        let data: Data?
        switch url.path {
        case "/index.html":
            data = Data(Self.page.utf8)
            type = "text/html; charset=utf-8"
        case "/runtime.js":
            data = Self.bundled("converter.wasm-runtime.js")
            type = "text/javascript"
        case "/module.wasm":
            data = Self.bundled("converter.wasm")
            type = "application/wasm"
        case "/host-table.txt":
            data = Self.bundled("host-table.txt")
            type = "text/plain"
        case "/input.cs3":
            data = input
        default:
            data = nil
        }
        if let data {
            reply(task, status: 200, data: data, type: type)
        } else {
            reply(task, status: 404, data: Data(), type: "text/plain")
        }
    }

    private static func body(of request: URLRequest) -> Data {
        var body = request.httpBody ?? Data()
        guard body.isEmpty, let stream = request.httpBodyStream else { return body }
        stream.open()
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 {
                break
            }
            body.append(buffer, count: count)
        }
        stream.close()
        return body
    }

    func webView(_: WKWebView, stop _: any WKURLSchemeTask) {}

    private func reply(_ task: any WKURLSchemeTask, status: Int, data: Data, type: String) {
        guard let url = task.request.url,
              let response = HTTPURLResponse(
                  url: url,
                  statusCode: status,
                  httpVersion: "HTTP/1.1",
                  headerFields: [
                      "Content-Type": type,
                      "Content-Length": "\(data.count)",
                      "Cache-Control": "no-store",
                  ]
              )
        else { return }
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    private static func bundled(_ name: String) -> Data? {
        guard let dir = bundleDir else { return nil }
        return try? Data(contentsOf: dir.appendingPathComponent(name), options: .mappedIfSafe)
    }

    // swiftlint:disable line_length
    private static let page = """
    <!doctype html><html><head><meta charset="utf-8"><script src="runtime.js"></script></head><body><script>
    let mod = null, table = '';
    async function ensure() {
      if (typeof WebAssembly === 'undefined' || typeof TeaVM === 'undefined') throw new Error('no WebAssembly');
      if (mod) return;
      const [wasm, tableBuf] = await Promise.all(['module.wasm', 'host-table.txt'].map(p => fetch(p).then(r => { if (!r.ok) throw new Error(p + ' ' + r.status); return r.arrayBuffer(); })));
      const tb = new Uint8Array(tableBuf);
      for (let i = 0; i < tb.length; i += 8192) table += String.fromCharCode.apply(null, tb.subarray(i, i + 8192));
      mod = await TeaVM.wasmGC.load(new Uint8Array(wasm));
    }
    window.yorinConvert = async (cells) => {
      const t0 = performance.now();
      await ensure();
      const input = await fetch('input.cs3').then(r => { if (!r.ok) throw new Error('input ' + r.status); return r.arrayBuffer(); });
      const t1 = performance.now();
      const out = mod.exports.convertToJar(new Int8Array(input), table, cells);
      const t2 = performance.now();
      const jar = new Uint8Array(out.buffer, out.byteOffset, out.length);
      const r = await fetch('result', { method: 'POST', body: jar });
      if (!r.ok) throw new Error('result ' + r.status);
      return 'load ' + Math.round(t1 - t0) + ' ms, convert ' + Math.round(t2 - t1) + ' ms';
    };
    </script></body></html>
    """
    // swiftlint:enable line_length
}
