// Adapted from https://github.com/medium-gh/scancore (resources/plugins/prelude.js)
// Copyright (c) ScanCore contributors, MIT licence.
//
// Evaluated first in every plugin engine (JavaScriptCore, QuickJS-NG, dokar QuickJS),
// before vendor.js and runtime.js: the global names those look for, and the newer
// built-ins a bare engine may lack. Each polyfill is only installed when missing.

(function (g) {
    "use strict";
    if (typeof g.globalThis === "undefined") g.globalThis = g;
    g.self = g;
    g.window = g;

    function define(target, name, value) {
        if (!(name in target)) Object.defineProperty(target, name, { value: value, writable: true, configurable: true });
    }
    define(Object, "hasOwn", function (o, k) { return Object.prototype.hasOwnProperty.call(o, k); });
    define(Object, "fromEntries", function (entries) {
        var out = {};
        for (var e of entries) out[e[0]] = e[1];
        return out;
    });
    define(Object, "entries", function (o) { return Object.keys(o).map(function (k) { return [k, o[k]]; }); });
    define(Object, "values", function (o) { return Object.keys(o).map(function (k) { return o[k]; }); });
    define(Array.prototype, "includes", function (x, from) {
        var n = this.length;
        for (var i = from < 0 ? Math.max(0, n + from) : from || 0; i < n; ++i) {
            if (this[i] === x || (x !== x && this[i] !== this[i])) return true;
        }
        return false;
    });
    define(Array.prototype, "at", function (i) {
        i = Math.trunc(i) || 0;
        if (i < 0) i += this.length;
        return i < 0 || i >= this.length ? undefined : this[i];
    });
    define(String.prototype, "at", function (i) {
        i = Math.trunc(i) || 0;
        var s = String(this);
        if (i < 0) i += s.length;
        return i < 0 || i >= s.length ? undefined : s.charAt(i);
    });
    define(Array.prototype, "flat", function (depth) {
        depth = depth === undefined ? 1 : Math.trunc(depth);
        var out = [];
        (function walk(list, d) {
            for (var i = 0; i < list.length; ++i) {
                if (Array.isArray(list[i]) && d > 0) walk(list[i], d - 1);
                else if (i in list) out.push(list[i]);
            }
        })(this, depth);
        return out;
    });
    define(Array.prototype, "flatMap", function (fn, thisArg) { return Array.prototype.map.call(this, fn, thisArg).flat(1); });
    define(Array.prototype, "findLast", function (fn, thisArg) {
        for (var i = this.length - 1; i >= 0; --i) if (fn.call(thisArg, this[i], i, this)) return this[i];
        return undefined;
    });
    define(Array.prototype, "findLastIndex", function (fn, thisArg) {
        for (var i = this.length - 1; i >= 0; --i) if (fn.call(thisArg, this[i], i, this)) return i;
        return -1;
    });
    define(String.prototype, "padStart", function (n, pad) {
        var s = String(this);
        pad = pad === undefined ? " " : String(pad);
        if (!pad || s.length >= n) return s;
        var fill = "";
        while (fill.length < n - s.length) fill += pad;
        return fill.slice(0, n - s.length) + s;
    });
    define(String.prototype, "padEnd", function (n, pad) {
        var s = String(this);
        pad = pad === undefined ? " " : String(pad);
        if (!pad || s.length >= n) return s;
        var fill = "";
        while (fill.length < n - s.length) fill += pad;
        return s + fill.slice(0, n - s.length);
    });
    define(String.prototype, "replaceAll", function (search, replacement) {
        if (search instanceof RegExp) {
            if (!search.global) throw new TypeError("replaceAll needs a global regular expression");
            return this.replace(search, replacement);
        }
        return this.split(String(search)).join(typeof replacement === "function" ? replacement(String(search)) : replacement);
    });
    define(String.prototype, "matchAll", function (re) {
        var flags = re.flags.indexOf("g") >= 0 ? re.flags : re.flags + "g";
        var copy = new RegExp(re.source, flags), s = String(this), out = [], m;
        while ((m = copy.exec(s)) !== null) {
            out.push(m);
            if (m[0] === "") copy.lastIndex++;
        }
        return out[Symbol.iterator]();
    });
    define(String.prototype, "trimStart", function () { return this.replace(/^\s+/, ""); });
    define(String.prototype, "trimEnd", function () { return this.replace(/\s+$/, ""); });
    define(Promise, "allSettled", function (list) {
        return Promise.all(Array.from(list, function (p) {
            return Promise.resolve(p).then(function (value) { return { status: "fulfilled", value: value }; },
                                           function (reason) { return { status: "rejected", reason: reason }; });
        }));
    });
    define(Promise, "any", function (list) {
        return new Promise(function (resolve, reject) {
            var items = Array.from(list), left = items.length, errors = [];
            if (!left) reject(new Error("All promises were rejected"));
            items.forEach(function (p, i) {
                Promise.resolve(p).then(resolve, function (e) {
                    errors[i] = e;
                    if (--left === 0) reject(new Error("All promises were rejected"));
                });
            });
        });
    });
    define(g, "structuredClone", function (v) { return v === undefined ? undefined : JSON.parse(JSON.stringify(v)); });
    define(g, "queueMicrotask", function (fn) { Promise.resolve().then(fn); });
})(this);
