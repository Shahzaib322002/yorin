// Adapted from https://github.com/medium-gh/scancore (resources/plugins/runtime.js)
// Copyright (c) ScanCore contributors, MIT licence.
//
// Yorin's side of the LNReader plugin API, evaluated once per plugin engine after
// prelude.js and vendor.js. It talks to its host only through `__novelHost`:
//
//   http(requestJSON, cb)   request {url, method, headers, body?, bodyBase64?, encoding?};
//                           cb gets {status, url, headers, bodyBase64 | body} or {error}
//   setTimer(id, ms)        later the host calls the global __fireTimer(id)
//   clearTimer(id)
//   storageGet(key) / storageSet(key, json) ("" deletes) / storageKeys() / storageClear()
//                           per plugin (one engine context per plugin)
//   log(level, msg)
//   progress(json)          optional: {phase, message?, remainingSeconds?} of the running resolveBookFile (see
//                           `@libs/progress`); a host without it simply never shows progress
//
// and exposes `__novelRuntime.{load, describe, invoke, cancel}`. A plugin's `customJS` is never run.

(function (global) {
    "use strict";

    var host = global.__novelHost || {};
    var vendor = global.__vendor || {};
    var currentPluginId = "";

    function hasOwn(o, k) { return Object.prototype.hasOwnProperty.call(o, k); }

    // ------------------------------------------------------------ errors
    // kind is one of missingModule | challenge | http | plugin.
    function makeError(message, kind, extra) {
        var e = new Error(message);
        e.kind = kind;
        if (extra) for (var k in extra) if (hasOwn(extra, k)) e[k] = extra[k];
        return e;
    }

    // ------------------------------------------------------------ console
    function show(v) {
        if (typeof v === "string") return v;
        if (v instanceof Error) return v.message;
        try { return JSON.stringify(v); } catch (e) { return String(v); }
    }
    function logger(level) {
        return function () {
            if (typeof host.log !== "function") return;
            host.log(level, Array.prototype.map.call(arguments, show).join(" "));
        };
    }
    global.console = { log: logger("info"), info: logger("info"), debug: logger("debug"), warn: logger("warn"), error: logger("error") };
    if (!global.performance) global.performance = { now: function () { return Date.now(); } };

    // ------------------------------------------------------------ timers
    var timers = {};
    var timerOwner = {};
    var nextTimer = 1;
    // The running resolveBookFile call (0: none). Timers and requests started while it runs belong to it, so a cancel
    // can stop them and a late answer after it ended is dropped (see "progress and cancel" below).
    var activeResolve = 0;
    var resolveSeq = 0;
    function schedule(id, fn, ms) {
        timers[id] = fn;
        if (!hasOwn(timerOwner, id)) timerOwner[id] = activeResolve;
        host.setTimer(id, Math.max(0, Number(ms) || 0));
    }
    global.setTimeout = function (fn, ms) {
        var args = Array.prototype.slice.call(arguments, 2);
        var id = nextTimer++;
        schedule(id, function () { fn.apply(null, args); }, ms);
        return id;
    };
    global.clearTimeout = function (id) {
        if (hasOwn(timers, id)) { delete timers[id]; delete timerOwner[id]; host.clearTimer(id); }
    };
    global.setInterval = function (fn, ms) {
        var args = Array.prototype.slice.call(arguments, 2);
        var id = nextTimer++;
        var tick = function () { schedule(id, tick, ms); fn.apply(null, args); };
        schedule(id, tick, ms);
        return id;
    };
    global.clearInterval = global.clearTimeout;
    global.__fireTimer = function (id) {
        var fn = timers[id];
        delete timers[id];
        delete timerOwner[id];
        if (fn) fn();
    };

    // ------------------------------------------------------------ bytes, base64, text
    var B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    var B64_LOOKUP = {};
    for (var bi = 0; bi < B64.length; ++bi) B64_LOOKUP[B64.charAt(bi)] = bi;

    function bytesToBase64(bytes) {
        var out = "";
        for (var i = 0; i < bytes.length; i += 3) {
            var a = bytes[i], b = i + 1 < bytes.length ? bytes[i + 1] : -1, c = i + 2 < bytes.length ? bytes[i + 2] : -1;
            out += B64.charAt(a >> 2) + B64.charAt(((a & 3) << 4) | (b < 0 ? 0 : b >> 4));
            out += b < 0 ? "=" : B64.charAt(((b & 15) << 2) | (c < 0 ? 0 : c >> 6));
            out += c < 0 ? "=" : B64.charAt(c & 63);
        }
        return out;
    }
    function base64ToBytes(text) {
        var s = String(text).replace(/[\s=]+/g, "");
        var out = new Uint8Array(Math.floor(s.length * 3 / 4));
        var n = 0, acc = 0, bits = 0;
        for (var i = 0; i < s.length; ++i) {
            var v = B64_LOOKUP[s.charAt(i)];
            if (v === undefined) throw new Error("The string to be decoded is not correctly encoded.");
            acc = (acc << 6) | v;
            bits += 6;
            if (bits >= 8) { bits -= 8; out[n++] = (acc >> bits) & 255; }
        }
        return out.subarray(0, n);
    }
    global.btoa = function (s) {
        s = String(s);
        var bytes = new Uint8Array(s.length);
        for (var i = 0; i < s.length; ++i) {
            var c = s.charCodeAt(i);
            if (c > 255) throw new Error("The string to be encoded contains characters outside of the Latin1 range.");
            bytes[i] = c;
        }
        return bytesToBase64(bytes);
    };
    global.atob = function (s) {
        var bytes = base64ToBytes(s), out = "";
        for (var i = 0; i < bytes.length; i += 8192) out += String.fromCharCode.apply(null, bytes.subarray(i, i + 8192));
        return out;
    };

    function utf8Encode(str) {
        var out = [];
        for (var i = 0; i < str.length; ++i) {
            var c = str.charCodeAt(i);
            if (c >= 0xd800 && c <= 0xdbff && i + 1 < str.length) {
                var d = str.charCodeAt(i + 1);
                if (d >= 0xdc00 && d <= 0xdfff) { c = 0x10000 + ((c - 0xd800) << 10) + (d - 0xdc00); ++i; }
            }
            if (c >= 0xd800 && c <= 0xdfff) c = 0xfffd;
            if (c < 0x80) out.push(c);
            else if (c < 0x800) out.push(0xc0 | (c >> 6), 0x80 | (c & 63));
            else if (c < 0x10000) out.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63));
            else out.push(0xf0 | (c >> 18), 0x80 | ((c >> 12) & 63), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63));
        }
        return new Uint8Array(out);
    }
    function fromCodes(codes) {
        var out = "";
        for (var i = 0; i < codes.length; i += 8192) out += String.fromCharCode.apply(null, codes.slice(i, i + 8192));
        return out;
    }
    function utf8Decode(bytes) {
        var codes = [], i = 0, n = bytes.length;
        if (n >= 3 && bytes[0] === 0xef && bytes[1] === 0xbb && bytes[2] === 0xbf) i = 3;
        while (i < n) {
            var b = bytes[i++], cp = 0xfffd, need = 0, min = 0;
            if (b < 0x80) cp = b;
            else if (b >= 0xc2 && b <= 0xdf) { need = 1; cp = b & 31; min = 0x80; }
            else if (b >= 0xe0 && b <= 0xef) { need = 2; cp = b & 15; min = 0x800; }
            else if (b >= 0xf0 && b <= 0xf4) { need = 3; cp = b & 7; min = 0x10000; }
            if (need) {
                var ok = i + need <= n;
                for (var k = 0; ok && k < need; ++k) {
                    var cb = bytes[i + k];
                    if ((cb & 0xc0) !== 0x80) { ok = false; break; }
                    cp = (cp << 6) | (cb & 63);
                }
                if (ok && cp >= min && cp <= 0x10ffff && !(cp >= 0xd800 && cp <= 0xdfff)) i += need;
                else cp = 0xfffd;
            }
            if (cp >= 0x10000) { cp -= 0x10000; codes.push(0xd800 + (cp >> 10), 0xdc00 + (cp & 1023)); }
            else codes.push(cp);
        }
        return fromCodes(codes);
    }
    var CP1252 = [0x20ac, 0x81, 0x201a, 0x192, 0x201e, 0x2026, 0x2020, 0x2021, 0x2c6, 0x2030, 0x160, 0x2039, 0x152, 0x8d, 0x17d, 0x8f,
                  0x90, 0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014, 0x2dc, 0x2122, 0x161, 0x203a, 0x153, 0x9d, 0x17e, 0x178];
    function decodeBytes(bytes, label) {
        var enc = String(label || "utf-8").trim().toLowerCase();
        if (enc === "utf-8" || enc === "utf8" || enc === "unicode-1-1-utf-8") return utf8Decode(bytes);
        if (enc === "utf-16le" || enc === "utf-16") {
            var u = [];
            for (var i = 0; i + 1 < bytes.length; i += 2) u.push(bytes[i] | (bytes[i + 1] << 8));
            return fromCodes(u);
        }
        if (enc === "iso-8859-1" || enc === "latin1" || enc === "us-ascii" || enc === "ascii" || enc === "windows-1252" || enc === "cp1252") {
            var codes = [];
            for (var j = 0; j < bytes.length; ++j) {
                var b = bytes[j];
                codes.push(enc.indexOf("1252") >= 0 && b >= 0x80 && b < 0xa0 ? CP1252[b - 0x80] : b);
            }
            return fromCodes(codes);
        }
        throw new RangeError("The encoding label provided ('" + label + "') is invalid or not supported.");
    }
    function toBytes(input) {
        if (!input) return new Uint8Array(0);
        if (input instanceof ArrayBuffer) return new Uint8Array(input);
        if (input.buffer instanceof ArrayBuffer) return new Uint8Array(input.buffer, input.byteOffset || 0, input.byteLength);
        throw new TypeError("The provided value is not an ArrayBuffer or a view.");
    }
    function TextEncoder() { this.encoding = "utf-8"; }
    TextEncoder.prototype.encode = function (s) { return utf8Encode(String(s === undefined ? "" : s)); };
    function TextDecoder(label) { this.encoding = label || "utf-8"; decodeBytes(new Uint8Array(0), this.encoding); }
    TextDecoder.prototype.decode = function (input) { return decodeBytes(toBytes(input), this.encoding); };
    global.TextEncoder = TextEncoder;
    global.TextDecoder = TextDecoder;

    // ------------------------------------------------------------ URLSearchParams
    function decodePart(s) {
        try { return decodeURIComponent(s.replace(/\+/g, " ")); } catch (e) { return s; }
    }
    function encodePart(s) {
        return encodeURIComponent(s).replace(/%20/g, "+").replace(/[!'()~]/g, function (c) {
            return "%" + c.charCodeAt(0).toString(16).toUpperCase();
        });
    }
    function URLSearchParams(init) {
        this._list = [];
        if (init === undefined || init === null) return;
        if (typeof init === "string") {
            var s = init.charAt(0) === "?" ? init.slice(1) : init;
            var parts = s.split("&");
            for (var i = 0; i < parts.length; ++i) {
                if (!parts[i]) continue;
                var eq = parts[i].indexOf("=");
                this._list.push(eq < 0 ? [decodePart(parts[i]), ""]
                                       : [decodePart(parts[i].slice(0, eq)), decodePart(parts[i].slice(eq + 1))]);
            }
        } else if (init instanceof URLSearchParams) {
            this._list = init._list.slice();
        } else if (Array.isArray(init)) {
            for (var j = 0; j < init.length; ++j) this._list.push([String(init[j][0]), String(init[j][1])]);
        } else if (typeof init === "object") {
            for (var k in init) if (hasOwn(init, k)) this._list.push([k, String(init[k])]);
        }
    }
    var USP = URLSearchParams.prototype;
    USP.append = function (k, v) { this._list.push([String(k), String(v)]); this._changed(); };
    USP.set = function (k, v) {
        k = String(k);
        var found = false;
        this._list = this._list.filter(function (p) {
            if (p[0] !== k) return true;
            if (found) return false;
            found = true;
            p[1] = String(v);
            return true;
        });
        if (!found) this._list.push([k, String(v)]);
        this._changed();
    };
    USP.get = function (k) {
        for (var i = 0; i < this._list.length; ++i) if (this._list[i][0] === String(k)) return this._list[i][1];
        return null;
    };
    USP.getAll = function (k) { return this._list.filter(function (p) { return p[0] === String(k); }).map(function (p) { return p[1]; }); };
    USP.has = function (k) { return this.get(k) !== null; };
    USP["delete"] = function (k) { this._list = this._list.filter(function (p) { return p[0] !== String(k); }); this._changed(); };
    USP.sort = function () {
        this._list.sort(function (a, b) { return a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0; });
        this._changed();
    };
    USP.forEach = function (fn, thisArg) {
        for (var i = 0; i < this._list.length; ++i) fn.call(thisArg, this._list[i][1], this._list[i][0], this);
    };
    USP.keys = function () { return this._list.map(function (p) { return p[0]; })[Symbol.iterator](); };
    USP.values = function () { return this._list.map(function (p) { return p[1]; })[Symbol.iterator](); };
    USP.entries = function () { return this._list.map(function (p) { return [p[0], p[1]]; })[Symbol.iterator](); };
    USP[Symbol.iterator] = USP.entries;
    USP.toString = function () { return this._list.map(function (p) { return encodePart(p[0]) + "=" + encodePart(p[1]); }).join("&"); };
    USP._changed = function () { if (this._url) this._url._search = this.toString(); };
    global.URLSearchParams = URLSearchParams;

    // ------------------------------------------------------------ URL
    var SPECIAL = { "http:": "80", "https:": "443", "ws:": "80", "wss:": "443", "ftp:": "21", "file:": "" };
    function pctEncode(s, extra) {
        var out = "";
        for (var i = 0; i < s.length; ++i) {
            var c = s.charCodeAt(i), ch = s.charAt(i);
            if (c >= 0xd800 && c <= 0xdbff && i + 1 < s.length) { ch = s.substr(i, 2); ++i; }
            if (c <= 0x20 || c >= 0x7f || extra.indexOf(ch) >= 0) {
                var bytes = utf8Encode(ch);
                for (var k = 0; k < bytes.length; ++k) out += "%" + (bytes[k] < 16 ? "0" : "") + bytes[k].toString(16).toUpperCase();
            } else out += ch;
        }
        return out;
    }
    function normalizePath(path, special) {
        if (special) path = path.replace(/\\/g, "/");
        var segs = path.split("/"), out = [];
        for (var i = 0; i < segs.length; ++i) {
            var s = segs[i], low = s.toLowerCase();
            var last = i === segs.length - 1;
            if (low === ".." || low === ".%2e" || low === "%2e." || low === "%2e%2e") {
                if (out.length > 1) out.pop();
                if (last) out.push("");
            } else if (low === "." || low === "%2e") {
                if (last) out.push("");
            } else out.push(s);
        }
        var joined = out.join("/");
        return joined.charAt(0) === "/" ? joined : "/" + joined;
    }
    function splitHash(s) {
        var i = s.indexOf("#");
        return i < 0 ? [s, ""] : [s.slice(0, i), s.slice(i)];
    }
    function parseUrl(input, base) {
        input = String(input).replace(/^[\u0000- ]+|[\u0000- ]+$/g, "").replace(/[\t\n\r]/g, "");
        var m = /^([a-zA-Z][a-zA-Z0-9+.\-]*):/.exec(input);
        var parts = { protocol: "", username: "", password: "", hostname: "", port: "", pathname: "", search: "", hash: "", opaque: false };
        var rest, special;
        if (m) {
            parts.protocol = m[1].toLowerCase() + ":";
            special = hasOwn(SPECIAL, parts.protocol);
            rest = input.slice(m[0].length);
            if (special) rest = rest.replace(/^[\/\\]*/, "//");
            else if (rest.indexOf("//") !== 0) {
                var hs = splitHash(rest), qs = hs[0].indexOf("?");
                parts.opaque = true;
                parts.pathname = qs < 0 ? hs[0] : hs[0].slice(0, qs);
                parts.search = qs < 0 ? "" : hs[0].slice(qs + 1);
                parts.hash = hs[1] ? hs[1].slice(1) : "";
                return parts;
            }
        } else {
            if (!base) return null;
            var b = parseUrl(base);
            if (!b || b.opaque) return null;
            special = hasOwn(SPECIAL, b.protocol);
            parts.protocol = b.protocol;
            var h = splitHash(input), body = h[0], hash = h[1] ? h[1].slice(1) : "";
            var norm = special ? body.replace(/\\/g, "/") : body;
            if (norm.indexOf("//") === 0) {
                rest = norm + (h[1] || "");
            } else {
                parts.username = b.username; parts.password = b.password; parts.hostname = b.hostname; parts.port = b.port;
                var qi = body.indexOf("?");
                var pathPart = qi < 0 ? body : body.slice(0, qi);
                var query = qi < 0 ? null : body.slice(qi + 1);
                if (pathPart === "") {
                    parts.pathname = b.pathname;
                    parts.search = query === null ? b.search : query;
                } else {
                    if (pathPart.charAt(0) === "/" || (special && pathPart.charAt(0) === "\\")) parts.pathname = normalizePath(pathPart, special);
                    else parts.pathname = normalizePath(b.pathname.slice(0, b.pathname.lastIndexOf("/") + 1) + pathPart, special);
                    parts.search = query === null ? "" : query;
                }
                parts.pathname = pctEncode(parts.pathname, '"<>`{}');
                parts.search = pctEncode(parts.search, special ? "\"<>#'" : "\"<>#");
                parts.hash = pctEncode(hash, '"<>`');
                return parts;
            }
        }
        // rest starts with "//": authority, path, query, fragment.
        var hh = splitHash(rest);
        parts.hash = pctEncode(hh[1] ? hh[1].slice(1) : "", '"<>`');
        var afterSlashes = hh[0].slice(2), end = afterSlashes.length;
        for (var i = 0; i < afterSlashes.length; ++i) {
            var ch = afterSlashes.charAt(i);
            if (ch === "/" || ch === "?" || (special && ch === "\\")) { end = i; break; }
        }
        var authority = afterSlashes.slice(0, end), tail = afterSlashes.slice(end);
        var at = authority.lastIndexOf("@");
        if (at >= 0) {
            var cred = authority.slice(0, at), colon = cred.indexOf(":");
            parts.username = colon < 0 ? cred : cred.slice(0, colon);
            parts.password = colon < 0 ? "" : cred.slice(colon + 1);
            authority = authority.slice(at + 1);
        }
        var pm = /^(\[[^\]]*\]|[^:]*)(?::(\d*))?$/.exec(authority);
        if (!pm) return null;
        parts.hostname = pm[1].toLowerCase();
        try { if (parts.hostname.indexOf("%") >= 0) parts.hostname = decodeURIComponent(parts.hostname); } catch (e) { return null; }
        if (/[\s<>^|]/.test(parts.hostname)) return null;
        if (special && parts.protocol !== "file:" && !parts.hostname) return null;
        parts.port = pm[2] || "";
        if (parts.port !== "") {
            if (Number(parts.port) > 65535) return null;
            parts.port = String(Number(parts.port));
            if (parts.port === SPECIAL[parts.protocol]) parts.port = "";
        }
        var qi2 = tail.indexOf("?");
        var p = qi2 < 0 ? tail : tail.slice(0, qi2);
        parts.search = pctEncode(qi2 < 0 ? "" : tail.slice(qi2 + 1), special ? "\"<>#'" : "\"<>#");
        parts.pathname = special ? normalizePath(p, true) : (p ? pctEncode(normalizePath(p, false), '"<>`{}') : "");
        if (special) parts.pathname = pctEncode(parts.pathname, '"<>`{}');
        return parts;
    }
    function URL(input, base) {
        var parts = parseUrl(input, base === undefined ? undefined : String(base));
        if (!parts) throw new TypeError("Invalid URL: " + input);
        this.protocol = parts.protocol;
        this.username = parts.username;
        this.password = parts.password;
        this.hostname = parts.hostname;
        this.port = parts.port;
        this.pathname = parts.pathname;
        this._search = parts.search;
        this.hash = parts.hash ? "#" + parts.hash : "";
        this._opaque = parts.opaque;
        this._params = null;
    }
    URL.canParse = function (input, base) { return !!parseUrl(input, base === undefined ? undefined : String(base)); };
    Object.defineProperty(URL.prototype, "host", {
        get: function () { return this.hostname + (this.port ? ":" + this.port : ""); },
        set: function (v) {
            var m = /^([^:]*)(?::(\d*))?$/.exec(String(v));
            if (m) { this.hostname = m[1].toLowerCase(); if (m[2] !== undefined) this.port = m[2]; }
        }
    });
    Object.defineProperty(URL.prototype, "origin", {
        get: function () { return hasOwn(SPECIAL, this.protocol) && this.protocol !== "file:" ? this.protocol + "//" + this.host : "null"; }
    });
    Object.defineProperty(URL.prototype, "search", {
        get: function () { return this._search ? "?" + this._search : ""; },
        set: function (v) { this._search = String(v).replace(/^\?/, ""); this._params = null; }
    });
    Object.defineProperty(URL.prototype, "searchParams", {
        get: function () {
            if (!this._params) { this._params = new URLSearchParams(this._search); this._params._url = this; }
            return this._params;
        }
    });
    Object.defineProperty(URL.prototype, "href", {
        get: function () {
            if (this._opaque) return this.protocol + this.pathname + this.search + this.hash;
            var auth = this.username ? this.username + (this.password ? ":" + this.password : "") + "@" : "";
            return this.protocol + "//" + auth + this.host + this.pathname + this.search + this.hash;
        },
        set: function (v) { var u = new URL(v); for (var k in u) if (hasOwn(u, k)) this[k] = u[k]; }
    });
    URL.prototype.toString = function () { return this.href; };
    URL.prototype.toJSON = function () { return this.href; };
    global.URL = URL;

    // ------------------------------------------------------------ abort, forms, headers
    function AbortSignal() { this.aborted = false; this.reason = undefined; this._listeners = []; this.onabort = null; }
    AbortSignal.prototype.addEventListener = function (type, fn) { if (type === "abort") this._listeners.push(fn); };
    AbortSignal.prototype.removeEventListener = function (type, fn) {
        this._listeners = this._listeners.filter(function (f) { return f !== fn; });
    };
    AbortSignal.prototype.throwIfAborted = function () { if (this.aborted) throw this.reason; };
    AbortSignal.timeout = function (ms) {
        var c = new AbortController();
        global.setTimeout(function () { c.abort(new Error("The operation timed out.")); }, ms);
        return c.signal;
    };
    function AbortController() { this.signal = new AbortSignal(); }
    AbortController.prototype.abort = function (reason) {
        var s = this.signal;
        if (s.aborted) return;
        s.aborted = true;
        s.reason = reason === undefined ? new Error("The operation was aborted.") : reason;
        if (s.onabort) s.onabort();
        s._listeners.forEach(function (fn) { fn(); });
    };
    global.AbortController = AbortController;
    global.AbortSignal = AbortSignal;

    function FormData() { this._list = []; }
    FormData.prototype.append = function (k, v) { this._list.push([String(k), String(v)]); };
    FormData.prototype.set = function (k, v) { this["delete"](k); this.append(k, v); };
    FormData.prototype.get = function (k) {
        for (var i = 0; i < this._list.length; ++i) if (this._list[i][0] === String(k)) return this._list[i][1];
        return null;
    };
    FormData.prototype.getAll = function (k) { return this._list.filter(function (p) { return p[0] === String(k); }).map(function (p) { return p[1]; }); };
    FormData.prototype.has = function (k) { return this.get(k) !== null; };
    FormData.prototype["delete"] = function (k) { this._list = this._list.filter(function (p) { return p[0] !== String(k); }); };
    FormData.prototype.entries = function () { return this._list.slice()[Symbol.iterator](); };
    FormData.prototype[Symbol.iterator] = FormData.prototype.entries;
    global.FormData = FormData;

    function Headers(init) {
        this._map = {};
        if (!init) return;
        if (init instanceof Headers) init = init._map;
        if (Array.isArray(init)) for (var i = 0; i < init.length; ++i) this.set(init[i][0], init[i][1]);
        else for (var k in init) if (hasOwn(init, k) && init[k] !== undefined) this.set(k, init[k]);
    }
    Headers.prototype.set = function (k, v) { this._map[String(k).toLowerCase()] = String(v); };
    Headers.prototype.append = function (k, v) {
        var key = String(k).toLowerCase();
        this._map[key] = hasOwn(this._map, key) ? this._map[key] + ", " + v : String(v);
    };
    Headers.prototype.get = function (k) {
        var key = String(k).toLowerCase();
        return hasOwn(this._map, key) ? this._map[key] : null;
    };
    Headers.prototype.has = function (k) { return hasOwn(this._map, String(k).toLowerCase()); };
    Headers.prototype["delete"] = function (k) { delete this._map[String(k).toLowerCase()]; };
    Headers.prototype.forEach = function (fn, thisArg) { for (var k in this._map) fn.call(thisArg, this._map[k], k, this); };
    Headers.prototype.entries = function () {
        var m = this._map;
        return Object.keys(m).map(function (k) { return [k, m[k]]; })[Symbol.iterator]();
    };
    Headers.prototype.keys = function () { return Object.keys(this._map)[Symbol.iterator](); };
    Headers.prototype.values = function () { var m = this._map; return Object.keys(m).map(function (k) { return m[k]; })[Symbol.iterator](); };
    Headers.prototype[Symbol.iterator] = Headers.prototype.entries;
    global.Headers = Headers;

    // ------------------------------------------------------------ fetch
    // Seen while a plugin call runs; invoke() uses them to name a failure.
    var challengeSeen = false;
    // The URL of the response that showed the check, so the host's challenge window opens there (not `site`).
    var challengeUrl = "";
    // The last address the plugin asked for: a challenge the plugin reports itself (no check page seen here) opens
    // there, which is the real site even when the plugin's declared `site` is a placeholder.
    var lastRequestUrl = "";
    function sawChallenge(at) { challengeSeen = true; if (at && !challengeUrl) challengeUrl = String(at); }
    // A hard block seen while a plugin call runs (`isBlockPage`): the call fails with kind `blocked`, not `challenge`.
    var blockSeen = false;
    var blockUrl = "";
    function sawBlock(at) { blockSeen = true; if (at && !blockUrl) blockUrl = String(at); }
    var BLOCKED_MESSAGE = "The site refused the request.";
    function headerOf(headers, name) {
        if (!headers) return "";
        for (var k in headers) if (hasOwn(headers, k) && String(k).toLowerCase() === name) return String(headers[k]);
        return "";
    }
    // Cloudflare's refusal page ("Sorry, you have been blocked", error 1020 and its siblings): a 403 from a Cloudflare
    // server titled "Attention Required!" like a check, but with no check script and no way past. Never a block: an
    // answer with `cf-mitigated: challenge`, or whose page has a check's marks (contracts/fixtures/novels/cloudflare).
    var BLOCK_MARKS = ["sorry, you have been blocked", "you are unable to access", "cf-error-details", "error code: 1020", "access denied | "];
    var CHECK_MARKS = ["just a moment", "cf-chl", "challenge-platform", "turnstile"];
    function isBlockPage(headers, text) {
        if (headerOf(headers, "cf-mitigated").toLowerCase() === "challenge") return false;
        var head = String(text || "").slice(0, 16384).toLowerCase();
        if (CHECK_MARKS.some(function (m) { return head.indexOf(m) >= 0; })) return false;
        return BLOCK_MARKS.some(function (m) { return head.indexOf(m) >= 0; });
    }
    function looksLikeChallenge(r, text) {
        if (r.status !== 403 && r.status !== 429 && r.status !== 503) return false;
        var server = String((r.headers && (r.headers.server || r.headers.Server)) || "").toLowerCase();
        if (r.headers && (r.headers["cf-mitigated"] || r.headers["Cf-Mitigated"])) return true;
        if (isBlockPage(r.headers, text)) return false;
        var head = String(text || "").slice(0, 4000).toLowerCase();
        if (/just a moment|cf-chl|challenge-platform|attention required|captcha|ddos-guard|enable javascript and cookies/.test(head) ||
            (server.indexOf("cloudflare") >= 0 && r.status !== 429)) return true;
        // Any other protection page: a 403 or 503 that answers with a web page (not an API's JSON or text error) is
        // treated as a check, so the user gets the browser at the address that showed it.
        if (r.status === 429) return false;
        var type = String((r.headers && (r.headers["content-type"] || r.headers["Content-Type"])) || "").toLowerCase();
        return type.indexOf("text/html") >= 0 || /^\s*(<!doctype html|<html)/.test(head);
    }

    function Response(r, text, bytes) {
        this.status = r.status;
        this.ok = r.status >= 200 && r.status < 300;
        this.statusText = r.statusText || "";
        this.url = r.url;
        this.redirected = !!r.redirected;
        this.headers = new Headers(r.headers);
        this.bodyUsed = false;
        this._text = text;
        this._bytes = bytes;
    }
    Response.prototype.text = function () { return Promise.resolve(this._text()); };
    Response.prototype.json = function () {
        var self = this;
        return new Promise(function (resolve) { resolve(JSON.parse(self._text())); });
    };
    Response.prototype.arrayBuffer = function () {
        var b = this._bytes();
        return Promise.resolve(b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength));
    };
    Response.prototype.clone = function () { return this; };

    function multipart(list) {
        var boundary = "----YorinBoundary" + Math.random().toString(16).slice(2) + Date.now().toString(16);
        var body = "";
        list.forEach(function (p) {
            body += "--" + boundary + "\r\nContent-Disposition: form-data; name=\"" + p[0].replace(/"/g, "%22") + "\"\r\n\r\n" + p[1] + "\r\n";
        });
        return { type: "multipart/form-data; boundary=" + boundary, body: body + "--" + boundary + "--\r\n" };
    }

    function hostFetch(input, init, encoding) {
        init = init || {};
        return new Promise(function (resolve, reject) {
            var url = typeof input === "string" ? input : String(input && (input.href || input.url) || input);
            var signal = init.signal;
            if (signal && signal.aborted) { reject(signal.reason); return; }
            var method = String(init.method || "GET").toUpperCase();
            var headers = new Headers(init.headers)._map;
            var req = { url: url, method: method, headers: headers };
            var body = init.body;
            if (body !== undefined && body !== null && method !== "GET" && method !== "HEAD") {
                if (body instanceof FormData) {
                    var mp = multipart(body._list);
                    req.body = mp.body;
                    if (!headers["content-type"]) headers["content-type"] = mp.type;
                } else if (body instanceof URLSearchParams) {
                    req.body = body.toString();
                    if (!headers["content-type"]) headers["content-type"] = "application/x-www-form-urlencoded;charset=UTF-8";
                } else if (typeof body === "string") {
                    req.body = body;
                } else if (body instanceof ArrayBuffer || (body && body.buffer instanceof ArrayBuffer)) {
                    req.bodyBase64 = bytesToBase64(toBytes(body));
                } else req.body = String(body);
            }
            if (encoding) req.encoding = encoding;
            var done = false;
            var owner = activeResolve;
            if (signal) signal.addEventListener("abort", function () {
                if (done) return;
                done = true;
                reject(signal.reason);
            });
            if (typeof host.http !== "function") { reject(makeError("The host has no network.", "http")); return; }
            lastRequestUrl = req.url;
            host.http(JSON.stringify(req), function (res) {
                if (done) return;
                done = true;
                // An answer for a resolveBookFile call that was cancelled or has ended is dropped.
                if (owner && owner !== activeResolve) return;
                try {
                    if (typeof res === "string") res = JSON.parse(res);
                    if (!res || res.error) { reject(makeError("Could not reach " + url + (res && res.error ? ": " + res.error : ""), "http")); return; }
                    var bytes = null, text = null;
                    var getBytes = function () {
                        if (!bytes) bytes = res.bodyBase64 !== undefined ? base64ToBytes(res.bodyBase64) : utf8Encode(String(res.body || ""));
                        return bytes;
                    };
                    var getText = function () {
                        if (text === null) text = res.body !== undefined && res.body !== null ? String(res.body) : decodeBytes(getBytes(), encoding || "utf-8");
                        return text;
                    };
                    var response = new Response({
                        status: Number(res.status) || 0, statusText: res.statusText, url: res.url || url,
                        headers: res.headers, redirected: !!res.url && res.url !== url
                    }, getText, getBytes);
                    if (!response.ok) {
                        var sample;
                        try { sample = getText(); } catch (e) { sample = ""; }
                        if (looksLikeChallenge(res, sample)) { sawChallenge(res.url || url); response._challenge = true; }
                        else if (isBlockPage(res.headers, sample)) { sawBlock(res.url || url); response._blocked = true; }
                    }
                    resolve(response);
                } catch (e) { reject(e); }
            });
        });
    }
    global.fetch = function (input, init) { return hostFetch(input, init); };

    // ------------------------------------------------------------ storage
    // Per plugin, kept by the host as JSON strings; values may carry an expiry (ms since 1970).
    function Storage() {}
    Storage.prototype.set = function (key, value, expires) {
        var record = { created: new Date().toISOString(), value: value };
        if (expires !== undefined && expires !== null) record.expires = expires instanceof Date ? expires.getTime() : Number(expires);
        host.storageSet(String(key), JSON.stringify(record));
    };
    Storage.prototype.get = function (key, raw) {
        var text = host.storageGet(String(key));
        if (!text) return settingDefault(key, raw);
        var record;
        try { record = JSON.parse(text); } catch (e) { return undefined; }
        if (!record) return undefined;
        if (record.expires && Date.now() > record.expires) { this["delete"](key); return undefined; }
        if (!raw) return record.value;
        record.created = new Date(record.created);
        return record;
    };
    // A key the plugin declares in `pluginSettings` that the user never saved reads as the declared `value`.
    function settingDefault(key, raw) {
        var settings = plugin && plugin.pluginSettings;
        var entry = settings && Object.prototype.hasOwnProperty.call(settings, key) ? settings[key] : undefined;
        if (!entry || typeof entry !== "object" || entry.value === undefined) return undefined;
        return raw ? { created: new Date(0), value: entry.value } : entry.value;
    }
    Storage.prototype["delete"] = function (key) { host.storageSet(String(key), ""); };
    Storage.prototype.getAllKeys = function () { return host.storageKeys() || []; };
    Storage.prototype.clearAll = function () { host.storageClear(); };
    // The site's own localStorage / sessionStorage come from a web view; plugins get empty ones.
    function WebStorage() { this.db = {}; }
    WebStorage.prototype.get = function () { return this.db; };

    // ------------------------------------------------------------ modules
    var NovelStatus = {
        Unknown: "Unknown", Ongoing: "Ongoing", Completed: "Completed", Licensed: "Licensed",
        PublishingFinished: "Publishing Finished", Cancelled: "Cancelled", OnHiatus: "On Hiatus",
        STUB: "STUB", Inactive: "Inactive"
    };
    var FilterTypes = {
        TextInput: "Text", Picker: "Picker", CheckboxGroup: "Checkbox", Switch: "Switch",
        ExcludableCheckboxGroup: "XCheckbox", MultiText: "MultiText"
    };
    function isUrlAbsolute(url) {
        if (url) {
            if (url.indexOf("//") === 0) return true;
            if (url.indexOf("://") === -1) return false;
            if (url.indexOf(".") === -1) return false;
            if (url.indexOf("/") === -1) return false;
            if (url.indexOf(":") > url.indexOf("/")) return false;
            if (url.indexOf("://") < url.indexOf(".")) return true;
        }
        return false;
    }

    var PluginError = {
        Captcha: "Captcha error, please open in webview",
        Cloudflare: "Cloudflare is blocking requests. Try again later.",
        RateLimited: "Too many requests (429). Please try again later.",
        NotFound: "Content not found (404), it may have been removed from this source.",
        NovelNotFound: "Novel not found (404), it may have been removed from this source.",
        ChapterNotFound: "Chapter not found (404), it may have been removed from this source.",
        AuthRequired: "Authentication required. Please log in via WebView.",
        EmptyContent: "No readable content was found.",
        InvalidResponse: "Invalid response from source.",
        NetworkError: "Could not reach site, please try to open in webview."
    };
    var STATUS_TO_CODE = { 401: PluginError.AuthRequired, 403: PluginError.Cloudflare, 404: PluginError.NotFound, 429: PluginError.RateLimited, 503: PluginError.Cloudflare };
    function createPluginError(code, options) {
        options = options || {};
        var e = new Error(options.message || code);
        e.name = "PluginError";
        e.code = code;
        if (options.status !== undefined) e.status = options.status;
        if (options.url) e.url = options.url;
        return e;
    }
    function httpError(status, message, url) {
        var code = STATUS_TO_CODE[status] || PluginError.NetworkError;
        return createPluginError(code, {
            status: status, url: url,
            message: message || (code === PluginError.NetworkError && status ? "Could not reach site (" + status + "), please try to open in webview." : code)
        });
    }
    var CHALLENGE_TITLES = ["bot verification", "you are being redirected...", "un instant...", "one moment...", "just a moment...",
                            "redirecting...", "attention required! | cloudflare"];
    function isChallengeHtml(html, requestUrl, responseUrl) {
        var m = /<title[^>]*>([^<]*)<\/title>/i.exec(String(html));
        var title = m ? m[1].trim().toLowerCase() : "";
        if (!title || isBlockPage(null, html)) return false;
        return CHALLENGE_TITLES.indexOf(title) !== -1 || /\bcloudflare\b/i.test(title);
    }

    var fetchModule = {
        fetchApi: function (url, init) { return hostFetch(url, init); },
        fetchText: function (url, init, encoding) {
            return hostFetch(url, init, encoding).then(function (r) {
                var text = r._text();
                if (r._blocked) throw makeError(BLOCKED_MESSAGE, "blocked", { status: r.status, url: r.url || url });
                if (!r.ok) throw makeError(r._challenge ? "Blocked by a browser check at " + url : "Could not reach " + url + " (" + r.status + ")",
                                           r._challenge ? "challenge" : "http", { status: r.status, url: r.url || url });
                if (isChallengeHtml(text)) { sawChallenge(url); throw makeError("Blocked by a browser check at " + url, "challenge"); }
                if (isBlockPage(r.headers._map, text)) { sawBlock(r.url || url); throw makeError(BLOCKED_MESSAGE, "blocked", { status: r.status, url: r.url || url }); }
                return text;
            });
        },
        fetchFile: function (url, init) {
            return hostFetch(url, init).then(function (r) { return r.ok ? bytesToBase64(r._bytes()) : ""; }, function () { return ""; });
        }
        // fetchProto and fetchViaWebview are not provided: requiring them fails the call with a clear message.
    };
    var modules = {
        "@libs/fetch": fetchModule,
        "@libs/novelStatus": { NovelStatus: NovelStatus },
        "@libs/filterInputs": { FilterTypes: FilterTypes },
        "@libs/defaultCover": { defaultCover: "" },
        "@libs/isAbsoluteUrl": { isUrlAbsolute: isUrlAbsolute },
        "@libs/utils": { isUrlAbsolute: isUrlAbsolute },
        "@libs/storage": { storage: new Storage(), localStorage: new WebStorage(), sessionStorage: new WebStorage() },
        "@libs/pluginError": {
            PluginError: PluginError, createPluginError: createPluginError, httpError: httpError, isChallengeHtml: isChallengeHtml,
            checkResponse: function (response, options) {
                if (response.ok || (options && options.search && response.status === 404)) return response;
                if (response.status === 404 && options && options.notFoundCode) {
                    throw createPluginError(options.notFoundCode, { status: 404, message: options.message, url: response.url });
                }
                throw httpError(response.status, options && options.message, response.url);
            },
            assertNoChallenge: function (html, requestUrl, responseUrl, message) {
                if (isChallengeHtml(html, requestUrl, responseUrl)) {
                    sawChallenge(responseUrl || requestUrl);
                    throw createPluginError(PluginError.Captcha, { status: 403, message: message, url: responseUrl || requestUrl });
                }
            },
            isPluginError: function (e) {
                if (!(e instanceof Error) || typeof e.code !== "string") return false;
                return Object.keys(PluginError).some(function (k) { return PluginError[k] === e.code; });
            }
        },
        "@/types/constants": { defaultCover: "", NovelStatus: NovelStatus, PluginError: PluginError },
        "@/types/filters": { FilterTypes: FilterTypes },
        "urlencode": {
            encode: function (s) { return encodeURIComponent(s); },
            decode: function (s) { return decodePart(s); }
        }
    };
    ["cheerio", "htmlparser2", "dayjs", "@libs/aes"].forEach(function (name) {
        if (vendor[name]) modules[name] = vendor[name];
    });

    function requireModule(name) {
        name = String(name);
        if (hasOwn(modules, name)) return modules[name];
        throw makeError("needs " + name, "missingModule", { module: name });
    }
    global.require = requireModule;
    // A plugin may call require at load time or lazily; both fail the same way.
    global.__vendorMissing = ["cheerio", "htmlparser2", "dayjs"].filter(function (n) { return !vendor[n]; });

    // ------------------------------------------------------------ dispatcher
    var plugin = null;

    function errorJSON(e, defaultKind) {
        var kind = (e && e.kind) || defaultKind || "plugin";
        // A block page seen in this call names the failure the plugin made of it (its own 403 error, a Cloudflare
        // PluginError), unless a real check was seen too.
        if (blockSeen && !challengeSeen && e && (kind === "plugin" || kind === "http")) {
            var refused = { message: BLOCKED_MESSAGE, kind: "blocked" };
            var where = blockUrl || (typeof e.url === "string" ? e.url : "") || lastRequestUrl;
            if (/^https?:\/\//i.test(where)) refused.url = where;
            return JSON.stringify({ error: refused });
        }
        if (kind === "plugin" && e) {
            if (e.code === PluginError.Captcha || e.code === PluginError.Cloudflare || challengeSeen) kind = "challenge";
            else if (typeof e.status === "number" || e.code === PluginError.NetworkError || e.code === PluginError.RateLimited) kind = "http";
        }
        var message = e && e.message !== undefined ? String(e.message) : String(e);
        var error = { message: message, kind: kind };
        // The address to open in the browser: the one that showed the check, else the one that failed, else the last
        // one asked for (the plugin's declared `site` may be a placeholder, e.g. with a configurable base URL).
        var at = (kind === "challenge" ? challengeUrl : "") || (e && typeof e.url === "string" ? e.url : "") || lastRequestUrl;
        if ((kind === "challenge" || kind === "http" || kind === "blocked") && /^https?:\/\//i.test(at)) error.url = at;
        return JSON.stringify({ error: error });
    }

    function evaluate(source) {
        var module = { exports: {} };
        // eslint-disable-next-line no-new-func
        var fn = new Function("require", "module", "exports", "__filename", "__dirname", String(source));
        fn(requireModule, module, module.exports, "plugin.js", "/");
        var exp = module.exports;
        var candidate = exp && exp["default"] !== undefined ? exp["default"] : exp;
        if (typeof candidate === "function") candidate = new candidate();
        return candidate;
    }

    function load(source, pluginId) {
        plugin = null;
        challengeSeen = false; challengeUrl = ""; blockSeen = false; blockUrl = ""; lastRequestUrl = "";
        currentPluginId = String(pluginId || "");
        try {
            var p = evaluate(source);
            if (!p || typeof p.popularNovels !== "function" || typeof p.parseNovel !== "function" ||
                typeof p.parseChapter !== "function" || typeof p.searchNovels !== "function") {
                return errorJSON(makeError("This file is not an LNReader plugin.", "plugin"));
            }
            // customJS and customCSS are never used.
            plugin = p;
            return JSON.stringify({ ok: true });
        } catch (e) {
            return errorJSON(e);
        }
    }

    function plain(value) {
        return value === undefined ? null : JSON.parse(JSON.stringify(value));
    }

    function describe() {
        if (!plugin) return errorJSON(makeError("No plugin is loaded.", "plugin"));
        try {
            var out = {
                id: plugin.id,
                name: plugin.name,
                version: plugin.version,
                site: plugin.site,
                filters: plain(plugin.filters) || {},
                pluginSettings: plain(plugin.pluginSettings) || {},
                hasPages: typeof plugin.parsePage === "function"
            };
            // How the plugin's images are fetched ({method, headers, body}); left out when it declares none.
            var init = plain(plugin.imageRequestInit);
            if (init && typeof init === "object" && !Array.isArray(init)) out.imageRequestInit = init;
            // The source can offer whole books as files (getBookFiles); left out otherwise.
            if (typeof plugin.getBookFiles === "function") out.bookFiles = true;
            // The source turns a listed candidate into the file's address at download time (resolveBookFile).
            if (typeof plugin.resolveBookFile === "function") out.resolveBookFile = true;
            return JSON.stringify(out);
        } catch (e) { return errorJSON(e); }
    }

    // LNReader hands popularNovels the current filter values as {key: {type, value}}.
    function filterValues(filters, given) {
        var out = {};
        Object.keys(filters || {}).forEach(function (k) { out[k] = { type: filters[k].type, value: filters[k].value }; });
        Object.keys(given || {}).forEach(function (k) {
            var v = given[k];
            out[k] = v && typeof v === "object" && !Array.isArray(v) && "value" in v && "type" in v
                ? v : { type: out[k] ? out[k].type : undefined, value: v };
        });
        return out;
    }

    // ------------------------------------------------------------ book files
    // getBookFiles(novelPath) -> [{url, format?, name?, size?, headers?}]; the host downloads the files natively.
    // `format` is only a hint (the host detects the real format from the file's bytes): kept, trimmed and lower-cased,
    // when it is one of BOOK_FORMATS, else left out; the entry is kept either way.
    var BOOK_FILES_MAX = 20;
    var BOOK_NAME_MAX = 200;
    // Set by the host for every download; a plugin may not choose them.
    var HOST_HEADERS = { cookie: true, host: true, "content-length": true };
    var HEADER_NAME = /^[!#$%&'*+.^_`|~0-9A-Za-z-]+$/;
    var BOOK_FORMATS = { epub: true, pdf: true, mobi: true, azw: true, azw3: true, fb2: true, "fb2.zip": true,
                         djvu: true, cbz: true, cbr: true, txt: true, rtf: true, docx: true };

    function bookFileUrl(value) {
        if (typeof value !== "string") return null;
        var raw = value.trim();
        if (!raw) return null;
        var site = String(plugin.site || "");
        var href;
        if (isUrlAbsolute(raw) || /^[a-zA-Z][a-zA-Z0-9+.\-]*:/.test(raw)) href = raw;
        else href = site.replace(/\/+$/, "") + "/" + raw.replace(/^\/+/, "");
        var parts = parseUrl(href, site || undefined);
        if (!parts || (parts.protocol !== "http:" && parts.protocol !== "https:") || !parts.hostname) return null;
        try { return new URL(href, site || undefined).href; } catch (e) { return null; }
    }
    function bookFileName(value) {
        if (typeof value !== "string") return null;
        var segs = value.replace(/[\u0000-\u001f\u007f]/g, "").split(/[\/\\]+/).map(function (x) { return x.trim(); })
                        .filter(function (x) { return x !== "" && x !== "." && x !== ".."; });
        var name = segs.length ? segs[segs.length - 1] : "";
        if (name.length > BOOK_NAME_MAX) {
            var cut = BOOK_NAME_MAX, c = name.charCodeAt(cut - 1);
            if (c >= 0xd800 && c <= 0xdbff) --cut;
            name = name.slice(0, cut).trim();
        }
        return name || null;
    }
    function bookFileHeaders(value) {
        if (!value || typeof value !== "object" || Array.isArray(value)) return null;
        var out = {}, any = false;
        for (var k in value) {
            if (!hasOwn(value, k)) continue;
            var v = value[k], name = String(k).toLowerCase();
            if (typeof v !== "string" || !HEADER_NAME.test(k) || hasOwn(HOST_HEADERS, name) || /[\r\n\u0000]/.test(v)) continue;
            out[name] = v;
            any = true;
        }
        return any ? out : null;
    }
    // One entry, checked and cleaned; null when it has no usable url.
    function validBookFile(f) {
        if (!f || typeof f !== "object" || Array.isArray(f)) return null;
        var url = bookFileUrl(f.url);
        if (!url) return null;
        var entry = { url: url };
        var format = typeof f.format === "string" ? f.format.trim().toLowerCase() : "";
        if (hasOwn(BOOK_FORMATS, format)) entry.format = format;
        var name = bookFileName(f.name);
        if (name) entry.name = name;
        if (typeof f.size === "number" && Number.isSafeInteger(f.size) && f.size >= 0) entry.size = f.size;
        var headers = bookFileHeaders(f.headers);
        if (headers) entry.headers = headers;
        return entry;
    }
    function validBookFiles(list) {
        var out = [], seen = {};
        if (!Array.isArray(list)) return out;
        for (var i = 0; i < list.length && out.length < BOOK_FILES_MAX; ++i) {
            var entry = validBookFile(list[i]);
            if (!entry || hasOwn(seen, entry.url)) continue;
            seen[entry.url] = true;
            out.push(entry);
        }
        return out;
    }
    // resolveBookFile(candidate, novelPath) -> one entry, checked like a getBookFiles entry. Called by the host right
    // before each download, never cached; the plugin returns metadata only, the host downloads.
    function resolvedBookFile(value) {
        var entry = validBookFile(value);
        if (!entry) throw makeError("The source could not resolve this file.", "plugin");
        return entry;
    }

    // ------------------------------------------------------------ progress and cancel
    // `require("@libs/progress").reportProgress({phase, message?, remainingSeconds?})`: lets a plugin tell the user what
    // a long resolveBookFile is doing ("Waiting for the download link, 12 s"). Only while a resolveBookFile call runs:
    // anywhere else it does nothing, as after the call ended or was cancelled. Never throws. The host decides how to
    // show it; a host without `progress` ignores it. Nothing but these three fields leaves the runtime.
    var PROGRESS_PHASES = { preparing: true, checking: true, waiting: true, resolving: true, downloading: true };
    var PROGRESS_MESSAGE_MAX = 120;
    function progressMessage(value) {
        if (typeof value !== "string") return "";
        var text = value.replace(/[\u0000-\u001f\u007f-\u009f\u2028\u2029]+/g, " ").replace(/\s+/g, " ").trim();
        if (text.length > PROGRESS_MESSAGE_MAX) {
            var cut = PROGRESS_MESSAGE_MAX, c = text.charCodeAt(cut - 1);
            if (c >= 0xd800 && c <= 0xdbff) --cut;
            text = text.slice(0, cut).trim();
        }
        return text;
    }
    function reportProgress(update) {
        try {
            if (!activeResolve || typeof host.progress !== "function") return;
            if (!update || typeof update !== "object" || Array.isArray(update)) return;
            var phase = typeof update.phase === "string" ? update.phase.trim().toLowerCase() : "";
            if (!hasOwn(PROGRESS_PHASES, phase)) return;
            var out = { phase: phase };
            var message = progressMessage(update.message);
            if (message) out.message = message;
            var seconds = Number(update.remainingSeconds);
            if (update.remainingSeconds !== undefined && update.remainingSeconds !== null && isFinite(seconds)) {
                out.remainingSeconds = Math.min(60, Math.max(0, Math.round(seconds)));
            }
            host.progress(JSON.stringify(out));
        } catch (e) { /* progress never breaks a call */ }
    }
    modules["@libs/progress"] = { reportProgress: reportProgress };

    // Stops the running resolveBookFile call: its timers are cleared, its pending requests will be ignored and
    // nothing more is reported. The host stops waiting for the call itself.
    function cancel() {
        var token = activeResolve;
        if (!token) return;
        activeResolve = 0;
        Object.keys(timerOwner).forEach(function (key) {
            if (timerOwner[key] !== token) return;
            delete timerOwner[key];
            if (hasOwn(timers, key)) { delete timers[key]; host.clearTimer(Number(key)); }
        });
    }

    var METHODS = {
        popularNovels: function (a) {
            var opts = a[1] || {};
            return plugin.popularNovels(Number(a[0]) || 1, { showLatestNovels: !!opts.showLatestNovels, filters: filterValues(plugin.filters, opts.filters) });
        },
        searchNovels: function (a) { return plugin.searchNovels(String(a[0]), Number(a[1]) || 1); },
        parseNovel: function (a) { return plugin.parseNovel(String(a[0])); },
        parsePage: function (a) { return plugin.parsePage(String(a[0]), String(a[1])); },
        parseChapter: function (a) { return plugin.parseChapter(String(a[0])); },
        getBookFiles: function (a) {
            return Promise.resolve(plugin.getBookFiles(String(a[0]))).then(validBookFiles);
        },
        resolveBookFile: function (a) {
            var candidate = a[0] && typeof a[0] === "object" && !Array.isArray(a[0]) ? a[0] : {};
            return Promise.resolve(plugin.resolveBookFile(candidate, String(a[1] === undefined ? "" : a[1]))).then(resolvedBookFile);
        },
        getFilterSuggestions: function (a) { return plugin.getFilterSuggestions(String(a[0]), String(a[1] === undefined ? "" : a[1])); },
        resolveUrl: function (a) {
            if (typeof plugin.resolveUrl === "function") return plugin.resolveUrl(String(a[0]), !!a[1]);
            var path = String(a[0]);
            return isUrlAbsolute(path) ? path : String(plugin.site || "").replace(/\/+$/, "") + "/" + path.replace(/^\/+/, "");
        }
    };

    function invoke(method, argsJSON, cb) {
        var finished = false;
        function finish(json) {
            if (finished) return;
            finished = true;
            cb(json);
        }
        challengeSeen = false; challengeUrl = ""; blockSeen = false; blockUrl = ""; lastRequestUrl = "";
        var resolveToken = 0;
        if (method === "resolveBookFile") { resolveToken = ++resolveSeq; activeResolve = resolveToken; }
        var finishCall = finish;
        finish = function (json) {
            if (resolveToken && activeResolve === resolveToken) activeResolve = 0;
            finishCall(json);
        };
        try {
            if (!plugin) throw makeError("No plugin is loaded.", "plugin");
            if (method === "getBookFiles" && typeof plugin.getBookFiles !== "function") {
                throw makeError("This source has no book files.", "plugin");
            }
            if (method === "resolveBookFile" && typeof plugin.resolveBookFile !== "function") {
                throw makeError("This source does not resolve book files.", "plugin");
            }
            if (!hasOwn(METHODS, method) || (method !== "resolveUrl" && typeof plugin[method] !== "function")) {
                throw makeError("The plugin does not implement " + method + ".", "plugin");
            }
            var args = argsJSON ? JSON.parse(argsJSON) : [];
            if (!Array.isArray(args)) args = [args];
            var value = METHODS[method](args);
            Promise.resolve(value).then(function (result) {
                var json;
                try { json = JSON.stringify(result === undefined ? null : result); } catch (e) { finish(errorJSON(e)); return; }
                finish(json === undefined ? "null" : json);
            }, function (e) { finish(errorJSON(e)); });
        } catch (e) {
            finish(errorJSON(e));
        }
    }

    global.__novelRuntime = { load: load, describe: describe, invoke: invoke, cancel: cancel };
})(this);
