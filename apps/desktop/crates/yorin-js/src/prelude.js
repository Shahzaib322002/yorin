// Installed before every extension script (host API level 2). Builds `__host` from the native bridge and
// hides the bridge itself, so scripts see only ECMAScript built-ins and `__host` (sdk/src/host.ts).
(function (N) {
  "use strict";
  const wrap = (d, n) => (n < 0 ? null : new HostElement(d, n));
  const wrapAll = (d, list) => list.map((n) => new HostElement(d, n));
  class HostElement {
    constructor(d, n) {
      this.__d = d;
      this.__n = n;
    }
    select(css) {
      return wrapAll(this.__d, N.select(this.__d, this.__n, String(css)));
    }
    selectFirst(css) {
      return wrap(this.__d, N.selectFirst(this.__d, this.__n, String(css)));
    }
    text() {
      return N.text(this.__d, this.__n);
    }
    ownText() {
      return N.ownText(this.__d, this.__n);
    }
    wholeText() {
      return N.wholeText(this.__d, this.__n);
    }
    html() {
      return N.html(this.__d, this.__n);
    }
    outerHtml() {
      return N.outerHtml(this.__d, this.__n);
    }
    attr(name) {
      return N.attr(this.__d, this.__n, String(name));
    }
    hasAttr(name) {
      return N.hasAttr(this.__d, this.__n, String(name));
    }
    absUrl(name) {
      return N.absUrl(this.__d, this.__n, String(name));
    }
    tagName() {
      return N.tagName(this.__d, this.__n);
    }
    id() {
      return N.id(this.__d, this.__n);
    }
    hasClass(name) {
      return N.hasClass(this.__d, this.__n, String(name));
    }
    data() {
      return N.data(this.__d, this.__n);
    }
    val() {
      return N.val(this.__d, this.__n);
    }
    parent() {
      return wrap(this.__d, N.parent(this.__d, this.__n));
    }
    children() {
      return wrapAll(this.__d, N.children(this.__d, this.__n));
    }
    nextElementSibling() {
      return wrap(this.__d, N.next(this.__d, this.__n));
    }
    previousElementSibling() {
      return wrap(this.__d, N.prev(this.__d, this.__n));
    }
    location() {
      return N.location(this.__d);
    }
  }
  const host = {
    apiLevel: 2,
    http: (payload, callback) => N.http(String(payload), callback),
    webview: (payload, callback) => N.webview(String(payload), callback),
    parseHtml(html, baseUri) {
      const [d, root] = N.parse(String(html), String(baseUri ?? ""));
      return new HostElement(d, root);
    },
    prefGet: (source, key) => N.prefGet(Number(source), String(key)),
    prefSet: (source, key, json) => N.prefSet(Number(source), String(key), String(json)),
    evaluate: (script) => N.evaluate(String(script)),
    md5: (text) => N.md5(String(text)),
    sha256: (text) => N.sha256(String(text)),
    base64Encode: (text) => N.base64Encode(String(text)),
    base64Decode: (text) => N.base64Decode(String(text)),
    log: (level, message) => N.log(String(level), String(message)),
  };
  Object.freeze(HostElement.prototype);
  Object.defineProperty(globalThis, "__host", { value: Object.freeze(host), enumerable: false });
})(globalThis.__native);
delete globalThis.__native;
