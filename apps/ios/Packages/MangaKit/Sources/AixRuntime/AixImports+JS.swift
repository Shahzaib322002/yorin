import Foundation
import JavaScriptCore
import WasmKit

/// A JavaScriptCore context behind a descriptor (`JsContext` in aidoku-rs). Used on the
/// source's queue only.
final class HostJSContext {
    let context: JSContext

    init?() {
        guard let context = JSContext() else { return nil }
        self.context = context
    }

    /// Evaluates `script` and returns its value as a string, or nil on an exception.
    func evaluate(_ script: String, awaitPromise: Bool) -> String? {
        context.exception = nil
        guard var value = context.evaluateScript(script), context.exception == nil else { return nil }
        if awaitPromise, let settled = settle(value) {
            value = settled
        }
        guard !value.isUndefined, !value.isNull else { return "" }
        return value.toString()
    }

    /// The value a promise resolves to. JavaScriptCore runs promise jobs when a script evaluation
    /// returns, so an empty evaluation drains them.
    private func settle(_ value: JSValue) -> JSValue? {
        guard value.hasProperty("then") else { return nil }
        var settled: JSValue?
        let resolve: @convention(block) (JSValue) -> Void = { settled = $0 }
        let reject: @convention(block) (JSValue) -> Void = { _ in settled = nil }
        value.invokeMethod("then", withArguments: [resolve, reject])
        for _ in 0 ..< 100 where settled == nil {
            context.evaluateScript("")
        }
        return settled
    }
}

/// `js` result codes (`JsError` in aidoku-rs).
private enum JSCode {
    static let missingResult: Int32 = -1
    static let invalidContext: Int32 = -2
}

extension AixImports {
    private static func evaluate(_ instance: AixInstance, _ args: [Value], awaitPromise: Bool) throws -> [Value] {
        let script = try instance.readString(args.u32(1), count: args.int(2))
        guard let context = instance.descriptors.get(args.i32(0), as: HostJSContext.self) else {
            return result(JSCode.invalidContext)
        }
        guard let value = context.evaluate(script, awaitPromise: awaitPromise) else {
            return result(JSCode.missingResult)
        }
        return result(instance.descriptors.add(string: value))
    }

    /// WebViews need the main thread and a visible window; sources that rely on them fail
    /// with an "invalid context" error instead.
    private static let unsupportedWebView: Handler = { instance, _ in
        instance.host.log("WebView functions are not supported for Aidoku sources")
        return result(JSCode.invalidContext)
    }

    static let js: [String: Handler] = [
        "context_create": { instance, _ in
            guard let context = HostJSContext() else { return result(JSCode.invalidContext) }
            return result(instance.descriptors.add(context))
        },
        "context_eval": { instance, args in try evaluate(instance, args, awaitPromise: false) },
        "context_eval_async": { instance, args in try evaluate(instance, args, awaitPromise: true) },
        "context_get": { instance, args in
            let name = try instance.readString(args.u32(1), count: args.int(2))
            guard let context = instance.descriptors.get(args.i32(0), as: HostJSContext.self) else {
                return result(JSCode.invalidContext)
            }
            guard let value = context.context.objectForKeyedSubscript(name), !value.isUndefined else {
                return result(JSCode.missingResult)
            }
            return result(instance.descriptors.add(string: value.toString() ?? ""))
        },
        "webview_create": unsupportedWebView,
        "webview_set_rule_list": unsupportedWebView,
        "webview_load": unsupportedWebView,
        "webview_load_html": unsupportedWebView,
        "webview_wait_for_load": unsupportedWebView,
        "webview_eval": unsupportedWebView,
        "webview_eval_async": unsupportedWebView,
        "webview_add_user_script": unsupportedWebView,
        "webview_get_cookies": unsupportedWebView,
        "webview_delete_cookie": unsupportedWebView,
    ]
}
