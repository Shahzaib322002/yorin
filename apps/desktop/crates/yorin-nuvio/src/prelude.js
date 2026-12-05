// Yorin's host for Nuvio-format providers (docs/NUVIO_PLUGINS.md). Runs before crypto-js and the provider, in a
// fresh QuickJS context per run. Builds the globals a provider expects from the native bridge (`__native`), then
// hides the bridge: fetch (+ Headers, Response, AbortController), timers, console, atob/btoa, URL and
// URLSearchParams, crypto.getRandomValues, a cheerio subset, require() for the bundled modules, and the run entry
// point `__nuvio`.
(function (N, config) {
  'use strict';
  const g = globalThis;
  const id = String(config.providerId || 'provider');

  // MARK: console

  function show(value) {
    if (typeof value === 'string') return value;
    if (value instanceof Error) return value.name + ': ' + value.message;
    try {
      const json = JSON.stringify(value);
      return json === undefined ? String(value) : json;
    } catch (e) {
      return String(value);
    }
  }
  function logger(level) {
    return function () {
      const parts = [];
      for (let i = 0; i < arguments.length; i++) parts.push(show(arguments[i]));
      N.log(level, parts.join(' '));
    };
  }
  g.console = {
    log: logger('info'),
    info: logger('info'),
    debug: logger('debug'),
    warn: logger('warn'),
    error: logger('error'),
    trace: logger('debug'),
  };

  // MARK: timers

  g.setTimeout = function (fn, ms) {
    const args = Array.prototype.slice.call(arguments, 2);
    if (typeof fn !== 'function') return 0;
    return N.setTimer(Number(ms) || 0, function () {
      fn.apply(undefined, args);
    });
  };
  g.clearTimeout = function (handle) {
    if (handle != null) N.clearTimer(handle);
  };
  const intervals = new Map();
  let nextInterval = 1;
  g.setInterval = function (fn, ms) {
    const args = Array.prototype.slice.call(arguments, 2);
    const key = nextInterval++;
    const delay = Math.max(Number(ms) || 0, 10);
    const tick = function () {
      if (!intervals.has(key)) return;
      intervals.set(key, N.setTimer(delay, tick));
      fn.apply(undefined, args);
    };
    intervals.set(key, N.setTimer(delay, tick));
    return key;
  };
  g.clearInterval = function (key) {
    const timer = intervals.get(key);
    if (timer != null) N.clearTimer(timer);
    intervals.delete(key);
  };
  g.queueMicrotask = function (fn) {
    Promise.resolve().then(fn);
  };

  // MARK: base64, random

  g.btoa = function (text) {
    return N.btoa(String(text));
  };
  g.atob = function (text) {
    return N.atob(String(text));
  };
  g.crypto = {
    getRandomValues(array) {
      if (!array || typeof array.length !== 'number' || !array.buffer) {
        throw new TypeError('getRandomValues needs a typed array');
      }
      const bytes = N.randomBytes(array.byteLength);
      const view = new Uint8Array(array.buffer, array.byteOffset, array.byteLength);
      for (let i = 0; i < view.length; i++) view[i] = bytes[i];
      return array;
    },
    randomUUID() {
      const b = N.randomBytes(16);
      b[6] = (b[6] & 0x0f) | 0x40;
      b[8] = (b[8] & 0x3f) | 0x80;
      let hex = '';
      for (let i = 0; i < 16; i++) hex += (b[i] < 16 ? '0' : '') + b[i].toString(16);
      return (
        hex.slice(0, 8) +
        '-' +
        hex.slice(8, 12) +
        '-' +
        hex.slice(12, 16) +
        '-' +
        hex.slice(16, 20) +
        '-' +
        hex.slice(20)
      );
    },
  };

  // MARK: TextEncoder / TextDecoder (UTF-8)

  g.TextEncoder = class TextEncoder {
    get encoding() {
      return 'utf-8';
    }
    encode(text) {
      const s = unescape(encodeURIComponent(String(text === undefined ? '' : text)));
      const out = new Uint8Array(s.length);
      for (let i = 0; i < s.length; i++) out[i] = s.charCodeAt(i);
      return out;
    }
  };
  g.TextDecoder = class TextDecoder {
    get encoding() {
      return 'utf-8';
    }
    decode(bytes) {
      if (!bytes) return '';
      const view = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes.buffer || bytes);
      let s = '';
      for (let i = 0; i < view.length; i++) s += String.fromCharCode(view[i]);
      try {
        return decodeURIComponent(escape(s));
      } catch (e) {
        return s;
      }
    }
  };

  // MARK: URL, URLSearchParams

  function encodeParam(text) {
    return encodeURIComponent(text)
      .replace(/%20/g, '+')
      .replace(/[!'()~]/g, function (c) {
        return '%' + c.charCodeAt(0).toString(16).toUpperCase();
      });
  }
  function decodeParam(text) {
    try {
      return decodeURIComponent(text.replace(/\+/g, ' '));
    } catch (e) {
      return text;
    }
  }
  class URLSearchParams {
    constructor(init) {
      this._list = [];
      this._url = null;
      if (init == null) return;
      if (init instanceof URLSearchParams) {
        this._list = init._list.map((p) => [p[0], p[1]]);
      } else if (typeof init === 'string') {
        this._parse(init);
      } else if (Array.isArray(init)) {
        for (const pair of init) this._list.push([String(pair[0]), String(pair[1])]);
      } else if (typeof init === 'object') {
        for (const key of Object.keys(init)) this._list.push([key, String(init[key])]);
      }
    }
    _parse(text) {
      this._list = [];
      const s = text.charAt(0) === '?' ? text.slice(1) : text;
      if (!s) return;
      for (const part of s.split('&')) {
        if (!part) continue;
        const eq = part.indexOf('=');
        const key = eq < 0 ? part : part.slice(0, eq);
        const value = eq < 0 ? '' : part.slice(eq + 1);
        this._list.push([decodeParam(key), decodeParam(value)]);
      }
    }
    _changed() {
      if (this._url) this._url._setSearch(this.toString());
    }
    append(key, value) {
      this._list.push([String(key), String(value)]);
      this._changed();
    }
    delete(key) {
      key = String(key);
      this._list = this._list.filter((p) => p[0] !== key);
      this._changed();
    }
    get(key) {
      key = String(key);
      const found = this._list.find((p) => p[0] === key);
      return found ? found[1] : null;
    }
    getAll(key) {
      key = String(key);
      return this._list.filter((p) => p[0] === key).map((p) => p[1]);
    }
    has(key) {
      key = String(key);
      return this._list.some((p) => p[0] === key);
    }
    set(key, value) {
      key = String(key);
      value = String(value);
      const i = this._list.findIndex((p) => p[0] === key);
      if (i < 0) {
        this._list.push([key, value]);
      } else {
        this._list[i][1] = value;
        this._list = this._list.filter((p, j) => j <= i || p[0] !== key);
      }
      this._changed();
    }
    sort() {
      this._list.sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0));
      this._changed();
    }
    forEach(fn, thisArg) {
      for (const p of this._list.slice()) fn.call(thisArg, p[1], p[0], this);
    }
    keys() {
      return this._list.map((p) => p[0])[Symbol.iterator]();
    }
    values() {
      return this._list.map((p) => p[1])[Symbol.iterator]();
    }
    entries() {
      return this._list.map((p) => [p[0], p[1]])[Symbol.iterator]();
    }
    [Symbol.iterator]() {
      return this.entries();
    }
    get size() {
      return this._list.length;
    }
    toString() {
      return this._list.map((p) => encodeParam(p[0]) + '=' + encodeParam(p[1])).join('&');
    }
  }
  g.URLSearchParams = URLSearchParams;

  class URL {
    constructor(href, base) {
      const parsed = N.parseUrl(String(href), base === undefined ? undefined : String(base));
      if (parsed == null) throw new TypeError('Invalid URL: ' + href);
      this._apply(JSON.parse(parsed));
    }
    _apply(p) {
      this._p = p;
      const params = new URLSearchParams(p.search);
      params._url = this;
      this._params = params;
    }
    _reparse(href) {
      const parsed = N.parseUrl(href);
      if (parsed == null) throw new TypeError('Invalid URL: ' + href);
      const params = this._params;
      this._p = JSON.parse(parsed);
      params._parse(this._p.search);
    }
    _setSearch(query) {
      const p = this._p;
      const base = p.href.split('#')[0].split('?')[0];
      this._reparse(base + (query ? '?' + query : '') + p.hash);
    }
    get href() {
      return this._p.href;
    }
    set href(value) {
      this._reparse(String(value));
    }
    get protocol() {
      return this._p.protocol;
    }
    get username() {
      return this._p.username;
    }
    get password() {
      return this._p.password;
    }
    get host() {
      return this._p.hostname + (this._p.port ? ':' + this._p.port : '');
    }
    get hostname() {
      return this._p.hostname;
    }
    get port() {
      return this._p.port;
    }
    get pathname() {
      return this._p.pathname;
    }
    set pathname(value) {
      const p = this._p;
      let path = String(value);
      if (path.charAt(0) !== '/') path = '/' + path;
      this._reparse(p.origin + path + p.search + p.hash);
    }
    get search() {
      return this._p.search;
    }
    set search(value) {
      let q = String(value);
      if (q.charAt(0) === '?') q = q.slice(1);
      this._setSearch(q);
    }
    get hash() {
      return this._p.hash;
    }
    set hash(value) {
      let h = String(value);
      if (h && h.charAt(0) !== '#') h = '#' + h;
      this._reparse(this._p.href.split('#')[0] + h);
    }
    get origin() {
      return this._p.origin;
    }
    get searchParams() {
      return this._params;
    }
    toString() {
      return this._p.href;
    }
    toJSON() {
      return this._p.href;
    }
  }
  g.URL = URL;

  // MARK: fetch

  class Headers {
    constructor(init) {
      this._map = new Map();
      if (init == null) return;
      if (init instanceof Headers) {
        init.forEach((v, k) => this.append(k, v));
      } else if (Array.isArray(init)) {
        for (const pair of init) this.append(pair[0], pair[1]);
      } else if (typeof init === 'object') {
        for (const key of Object.keys(init)) {
          if (init[key] != null) this.append(key, init[key]);
        }
      }
    }
    append(name, value) {
      const key = String(name).toLowerCase();
      const prev = this._map.get(key);
      this._map.set(key, prev === undefined ? String(value) : prev + ', ' + String(value));
    }
    set(name, value) {
      this._map.set(String(name).toLowerCase(), String(value));
    }
    get(name) {
      const v = this._map.get(String(name).toLowerCase());
      return v === undefined ? null : v;
    }
    has(name) {
      return this._map.has(String(name).toLowerCase());
    }
    delete(name) {
      this._map.delete(String(name).toLowerCase());
    }
    forEach(fn, thisArg) {
      this._map.forEach((v, k) => fn.call(thisArg, v, k, this));
    }
    keys() {
      return this._map.keys();
    }
    values() {
      return this._map.values();
    }
    entries() {
      return this._map.entries();
    }
    [Symbol.iterator]() {
      return this._map.entries();
    }
    _pairs() {
      return Array.from(this._map.entries());
    }
  }
  g.Headers = Headers;

  const STATUS_TEXT = {
    200: 'OK',
    201: 'Created',
    204: 'No Content',
    206: 'Partial Content',
    301: 'Moved Permanently',
    302: 'Found',
    304: 'Not Modified',
    400: 'Bad Request',
    401: 'Unauthorized',
    403: 'Forbidden',
    404: 'Not Found',
    429: 'Too Many Requests',
    500: 'Internal Server Error',
    502: 'Bad Gateway',
    503: 'Service Unavailable',
  };

  class Response {
    constructor(body, init) {
      init = init || {};
      this._body = body == null ? '' : String(body);
      this.status = init.status === undefined ? 200 : Number(init.status);
      this.statusText = init.statusText || STATUS_TEXT[this.status] || '';
      this.ok = this.status >= 200 && this.status < 300;
      this.headers = init.headers instanceof Headers ? init.headers : new Headers(init.headers);
      this.url = init.url || '';
      this.redirected = !!init.redirected;
      this.type = 'basic';
      this.bodyUsed = false;
    }
    _take() {
      this.bodyUsed = true;
      return this._body;
    }
    text() {
      return Promise.resolve(this._take());
    }
    json() {
      // As the Nuvio app: a body that isn't JSON resolves to null.
      const body = this._take();
      try {
        return Promise.resolve(JSON.parse(body));
      } catch (e) {
        return Promise.resolve(null);
      }
    }
    arrayBuffer() {
      // Bodies cross as text: this is the UTF-8 encoding of that text, not the raw bytes.
      return Promise.resolve(new TextEncoder().encode(this._take()).buffer);
    }
    clone() {
      return new Response(this._body, {
        status: this.status,
        statusText: this.statusText,
        headers: new Headers(this.headers),
        url: this.url,
        redirected: this.redirected,
      });
    }
  }
  g.Response = Response;

  class AbortSignal {
    constructor() {
      this.aborted = false;
      this.reason = undefined;
      this._listeners = [];
      this.onabort = null;
    }
    addEventListener(type, fn) {
      if (type === 'abort' && typeof fn === 'function') this._listeners.push(fn);
    }
    removeEventListener(type, fn) {
      this._listeners = this._listeners.filter((f) => f !== fn);
    }
    throwIfAborted() {
      if (this.aborted) throw this.reason;
    }
    _abort(reason) {
      if (this.aborted) return;
      this.aborted = true;
      this.reason = reason === undefined ? abortError() : reason;
      const event = { type: 'abort', target: this };
      if (typeof this.onabort === 'function') this.onabort(event);
      for (const fn of this._listeners.slice()) fn(event);
    }
    static timeout(ms) {
      const controller = new AbortController();
      g.setTimeout(() => controller.abort(timeoutError()), ms);
      return controller.signal;
    }
  }
  function abortError() {
    const e = new Error('The operation was aborted');
    e.name = 'AbortError';
    return e;
  }
  function timeoutError() {
    const e = new Error('The operation timed out');
    e.name = 'TimeoutError';
    return e;
  }
  class AbortController {
    constructor() {
      this.signal = new AbortSignal();
    }
    abort(reason) {
      this.signal._abort(reason);
    }
  }
  g.AbortSignal = AbortSignal;
  g.AbortController = AbortController;

  function bodyText(body) {
    if (body == null) return undefined;
    if (typeof body === 'string') return body;
    if (body instanceof URLSearchParams) return body.toString();
    if (body instanceof Uint8Array || body instanceof ArrayBuffer) {
      return new TextDecoder().decode(body instanceof ArrayBuffer ? new Uint8Array(body) : body);
    }
    if (typeof body === 'object') return JSON.stringify(body);
    return String(body);
  }

  g.fetch = function (input, init) {
    init = init || {};
    const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input && input.url;
    if (!url) return Promise.reject(new TypeError('fetch needs a URL'));
    const headers = new Headers(init.headers);
    const body = bodyText(init.body);
    if (body !== undefined && init.body instanceof URLSearchParams && !headers.has('content-type')) {
      headers.set('content-type', 'application/x-www-form-urlencoded;charset=UTF-8');
    }
    const method = String(init.method || 'GET').toUpperCase();
    const signal = init.signal;
    return new Promise(function (resolve, reject) {
      if (signal && signal.aborted) {
        reject(signal.reason || abortError());
        return;
      }
      let settled = false;
      const onAbort = function () {
        if (settled) return;
        settled = true;
        reject(signal.reason || abortError());
      };
      if (signal) signal.addEventListener('abort', onAbort);
      const request = {
        url: String(url),
        method: method,
        headers: headers._pairs(),
        body: body,
        timeoutMs: typeof init.timeout === 'number' ? init.timeout : undefined,
        followRedirects: init.redirect !== 'manual',
      };
      try {
        N.fetch(JSON.stringify(request), function (error, json) {
          if (signal) signal.removeEventListener('abort', onAbort);
          if (settled) return;
          settled = true;
          if (error != null) {
            // As the Nuvio app: a request that never got an answer resolves with status 0 instead of rejecting.
            N.log('warn', 'fetch failed: ' + error + ' (' + method + ' ' + url + ')');
            resolve(new Response('', { status: 0, statusText: String(error), url: String(url) }));
            return;
          }
          const raw = JSON.parse(json);
          resolve(
            new Response(raw.body, {
              status: raw.status,
              headers: new Headers(raw.headers),
              url: raw.url,
              redirected: raw.url !== String(url),
            }),
          );
        });
      } catch (e) {
        settled = true;
        reject(e);
      }
    });
  };

  // MARK: axios (the subset providers use: get/post/request, params, headers, responseType, validateStatus)

  function axiosRequest(options) {
    const o = Object.assign({ method: 'get', headers: {} }, options || {});
    let url = String(
      o.baseURL && !/^https?:/i.test(o.url)
        ? o.baseURL.replace(/\/$/, '') + '/' + String(o.url).replace(/^\//, '')
        : o.url,
    );
    if (o.params) {
      const params = new URLSearchParams();
      for (const key of Object.keys(o.params)) {
        if (o.params[key] !== undefined && o.params[key] !== null) params.append(key, o.params[key]);
      }
      const q = params.toString();
      if (q) url += (url.indexOf('?') < 0 ? '?' : '&') + q;
    }
    const headers = new Headers(o.headers);
    let body = o.data;
    if (
      body !== undefined &&
      body !== null &&
      typeof body === 'object' &&
      !(body instanceof URLSearchParams)
    ) {
      if (!headers.has('content-type')) headers.set('content-type', 'application/json');
      body = JSON.stringify(body);
    }
    return g
      .fetch(url, {
        method: String(o.method).toUpperCase(),
        headers: headers,
        body: body,
        signal: o.signal,
        timeout: o.timeout || undefined,
        redirect: o.maxRedirects === 0 ? 'manual' : 'follow',
      })
      .then(function (res) {
        return res.text().then(function (text) {
          let data = text;
          if (o.responseType !== 'text') {
            try {
              data = JSON.parse(text);
            } catch (e) {
              data = text;
            }
          }
          const headerObject = {};
          res.headers.forEach(function (v, k) {
            headerObject[k] = v;
          });
          const response = {
            data: data,
            status: res.status,
            statusText: res.statusText,
            headers: headerObject,
            config: o,
            request: { responseURL: res.url },
          };
          const valid = o.validateStatus || ((s) => s >= 200 && s < 300);
          if (!valid(res.status)) {
            const error = new Error('Request failed with status code ' + res.status);
            error.response = response;
            error.isAxiosError = true;
            throw error;
          }
          return response;
        });
      });
  }
  function makeAxios(defaults) {
    const merged = (extra) => {
      const out = Object.assign({}, defaults, extra || {});
      out.headers = Object.assign({}, (defaults && defaults.headers) || {}, (extra && extra.headers) || {});
      return out;
    };
    const axios = function (config, extra) {
      if (typeof config === 'string') return axiosRequest(merged(Object.assign({}, extra, { url: config })));
      return axiosRequest(merged(config));
    };
    axios.request = (config) => axiosRequest(merged(config));
    for (const m of ['get', 'delete', 'head', 'options']) {
      axios[m] = (url, config) => axiosRequest(merged(Object.assign({}, config, { url: url, method: m })));
    }
    for (const m of ['post', 'put', 'patch']) {
      axios[m] = (url, data, config) =>
        axiosRequest(merged(Object.assign({}, config, { url: url, method: m, data: data })));
    }
    axios.create = (config) => makeAxios(merged(config));
    axios.defaults = defaults || {};
    axios.isAxiosError = (e) => !!(e && e.isAxiosError);
    return axios;
  }
  const axios = makeAxios({});
  axios.default = axios;

  // MARK: cheerio (a subset over the host's HTML parser)

  function makeNode(d, n) {
    const node = { __d: d, __n: n, type: 'tag' };
    Object.defineProperty(node, 'name', {
      get: () => N.tagName(d, n),
      enumerable: true,
    });
    Object.defineProperty(node, 'tagName', {
      get: () => N.tagName(d, n),
    });
    Object.defineProperty(node, 'attribs', {
      get: function () {
        const attrs = {};
        for (const pair of N.attributes(d, n)) attrs[pair[0]] = pair[1];
        return attrs;
      },
    });
    Object.defineProperty(node, 'children', {
      get: () => N.children(d, n).map((c) => makeNode(d, c)),
    });
    Object.defineProperty(node, 'parent', {
      get: () => {
        const p = N.parent(d, n);
        return p < 0 ? null : makeNode(d, p);
      },
    });
    return node;
  }

  function nodeKey(node) {
    return node.__d + ':' + node.__n;
  }

  class Cheerio {
    constructor(d, nodes, root) {
      this._d = d;
      this._root = root;
      this.length = nodes.length;
      for (let i = 0; i < nodes.length; i++) this[i] = nodes[i];
    }
    _nodes() {
      const out = [];
      for (let i = 0; i < this.length; i++) out.push(this[i]);
      return out;
    }
    _wrap(nodes) {
      const seen = new Set();
      const unique = nodes.filter((node) => {
        const key = nodeKey(node);
        if (seen.has(key)) return false;
        seen.add(key);
        return true;
      });
      return new Cheerio(this._d, unique, this._root);
    }
    _matches(selector) {
      if (typeof selector === 'function') return null;
      const all = N.select(this._d, N.root(this._d, 0), String(selector));
      return new Set(all);
    }
    find(selector) {
      const out = [];
      for (const node of this._nodes()) {
        for (const n of N.select(node.__d, node.__n, String(selector))) out.push(makeNode(node.__d, n));
      }
      return this._wrap(out);
    }
    children(selector) {
      let out = [];
      for (const node of this._nodes()) {
        for (const n of N.children(node.__d, node.__n)) out.push(makeNode(node.__d, n));
      }
      if (selector !== undefined) {
        const set = this._matches(selector);
        out = out.filter((node) => set.has(node.__n));
      }
      return this._wrap(out);
    }
    contents() {
      return this.children();
    }
    parent(selector) {
      let out = [];
      for (const node of this._nodes()) {
        const p = N.parent(node.__d, node.__n);
        if (p > 0) out.push(makeNode(node.__d, p));
      }
      if (selector !== undefined) {
        const set = this._matches(selector);
        out = out.filter((node) => set.has(node.__n));
      }
      return this._wrap(out);
    }
    parents(selector) {
      const set = selector === undefined ? null : this._matches(selector);
      const out = [];
      for (const node of this._nodes()) {
        let p = N.parent(node.__d, node.__n);
        while (p > 0) {
          if (!set || set.has(p)) out.push(makeNode(node.__d, p));
          p = N.parent(node.__d, p);
        }
      }
      return this._wrap(out);
    }
    closest(selector) {
      const set = this._matches(selector);
      const out = [];
      for (const node of this._nodes()) {
        let p = node.__n;
        while (p > 0) {
          if (set.has(p)) {
            out.push(makeNode(node.__d, p));
            break;
          }
          p = N.parent(node.__d, p);
        }
      }
      return this._wrap(out);
    }
    next(selector) {
      let out = [];
      for (const node of this._nodes()) {
        const n = N.next(node.__d, node.__n);
        if (n >= 0) out.push(makeNode(node.__d, n));
      }
      if (selector !== undefined) {
        const set = this._matches(selector);
        out = out.filter((node) => set.has(node.__n));
      }
      return this._wrap(out);
    }
    prev(selector) {
      let out = [];
      for (const node of this._nodes()) {
        const n = N.prev(node.__d, node.__n);
        if (n >= 0) out.push(makeNode(node.__d, n));
      }
      if (selector !== undefined) {
        const set = this._matches(selector);
        out = out.filter((node) => set.has(node.__n));
      }
      return this._wrap(out);
    }
    _walk(step, selector, until) {
      const set = selector === undefined ? null : this._matches(selector);
      const stop = until === undefined ? null : this._matches(until);
      const out = [];
      for (const node of this._nodes()) {
        let n = step(node.__d, node.__n);
        while (n >= 0) {
          if (stop && stop.has(n)) break;
          if (!set || set.has(n)) out.push(makeNode(node.__d, n));
          n = step(node.__d, n);
        }
      }
      return this._wrap(out);
    }
    nextAll(selector) {
      return this._walk((d, n) => N.next(d, n), selector);
    }
    prevAll(selector) {
      return this._walk((d, n) => N.prev(d, n), selector);
    }
    nextUntil(until, selector) {
      return this._walk((d, n) => N.next(d, n), selector, until);
    }
    prevUntil(until, selector) {
      return this._walk((d, n) => N.prev(d, n), selector, until);
    }
    siblings(selector) {
      let out = [];
      for (const node of this._nodes()) {
        const p = N.parent(node.__d, node.__n);
        if (p < 0) continue;
        for (const c of N.children(node.__d, p)) if (c !== node.__n) out.push(makeNode(node.__d, c));
      }
      if (selector !== undefined) {
        const set = this._matches(selector);
        out = out.filter((node) => set.has(node.__n));
      }
      return this._wrap(out);
    }
    first() {
      return this._wrap(this.length ? [this[0]] : []);
    }
    last() {
      return this._wrap(this.length ? [this[this.length - 1]] : []);
    }
    eq(i) {
      const index = i < 0 ? this.length + i : i;
      return this._wrap(index >= 0 && index < this.length ? [this[index]] : []);
    }
    slice(start, end) {
      return this._wrap(this._nodes().slice(start, end));
    }
    get(i) {
      if (i === undefined) return this._nodes();
      return this[i < 0 ? this.length + i : i];
    }
    toArray() {
      return this._nodes();
    }
    each(fn) {
      const nodes = this._nodes();
      for (let i = 0; i < nodes.length; i++) {
        if (fn.call(nodes[i], i, nodes[i]) === false) break;
      }
      return this;
    }
    map(fn) {
      const out = [];
      const nodes = this._nodes();
      for (let i = 0; i < nodes.length; i++) {
        const v = fn.call(nodes[i], i, nodes[i]);
        if (v == null) continue;
        if (Array.isArray(v)) out.push.apply(out, v);
        else out.push(v);
      }
      const result = new Cheerio(this._d, [], this._root);
      result.length = out.length;
      for (let i = 0; i < out.length; i++) result[i] = out[i];
      return result;
    }
    filter(test) {
      if (typeof test === 'function') {
        return this._wrap(this._nodes().filter((node, i) => test.call(node, i, node)));
      }
      const set = this._matches(test);
      return this._wrap(this._nodes().filter((node) => set.has(node.__n)));
    }
    not(test) {
      if (typeof test === 'function') {
        return this._wrap(this._nodes().filter((node, i) => !test.call(node, i, node)));
      }
      const set = this._matches(test);
      return this._wrap(this._nodes().filter((node) => !set.has(node.__n)));
    }
    is(test) {
      return this.filter(test).length > 0;
    }
    has(selector) {
      return this._wrap(
        this._nodes().filter((node) => N.select(node.__d, node.__n, String(selector)).length > 0),
      );
    }
    text() {
      return this._nodes()
        .map((node) => N.text(node.__d, node.__n))
        .join('');
    }
    html() {
      return this.length ? N.html(this[0].__d, this[0].__n) : null;
    }
    attr(name) {
      if (!this.length) return undefined;
      if (name === undefined) return this[0].attribs;
      const v = N.attr(this[0].__d, this[0].__n, String(name));
      return v == null ? undefined : v;
    }
    data(name) {
      if (!this.length) return undefined;
      const attrs = this[0].attribs;
      const camel = (s) => s.replace(/-([a-z])/g, (m, c) => c.toUpperCase());
      const all = {};
      for (const key of Object.keys(attrs)) {
        if (key.indexOf('data-') === 0) {
          let v = attrs[key];
          try {
            if (/^(true|false|null|-?\d+(\.\d+)?|[[{].*)$/.test(v)) v = JSON.parse(v);
          } catch (e) {
            /* keep the text */
          }
          all[camel(key.slice(5))] = v;
        }
      }
      return name === undefined ? all : all[camel(String(name))];
    }
    val() {
      return this.length ? N.val(this[0].__d, this[0].__n) : undefined;
    }
    hasClass(name) {
      return this._nodes().some((node) => {
        const cls = N.attr(node.__d, node.__n, 'class') || '';
        return cls.split(/\s+/).indexOf(String(name)) >= 0;
      });
    }
    toString() {
      return this._nodes()
        .map((node) => N.outerHtml(node.__d, node.__n))
        .join('');
    }
  }

  function load(html) {
    const d = N.parseHtml(String(html == null ? '' : html));
    const root = N.root(d, 0);
    const rootNode = makeNode(d, root);
    const $ = function (selector, context) {
      if (selector == null || selector === '') return new Cheerio(d, [], root);
      if (selector instanceof Cheerio) return selector;
      if (Array.isArray(selector)) return new Cheerio(d, selector, root);
      if (typeof selector === 'object' && selector.__n !== undefined)
        return new Cheerio(selector.__d, [selector], root);
      const css = String(selector);
      if (/^\s*</.test(css)) return load(css).root().children();
      if (context !== undefined) return $(context).find(css);
      return new Cheerio(d, [rootNode], root).find(css);
    };
    $.root = () => new Cheerio(d, [rootNode], root);
    $.html = (selector) => {
      if (selector === undefined) return N.outerHtml(d, root) || N.html(d, root);
      const s = $(selector);
      return s.length ? N.outerHtml(s[0].__d, s[0].__n) : null;
    };
    $.text = (selector) => (selector === undefined ? N.text(d, root) : $(selector).text());
    $.load = load;
    return $;
  }
  const cheerio = { load: load };
  cheerio.default = cheerio;

  // MARK: require, globals, the run

  const modules = {
    'cheerio-without-node-native': cheerio,
    cheerio: cheerio,
    'react-native-cheerio': cheerio,
    axios: axios,
  };
  g.require = function (name) {
    name = String(name);
    if (name === 'crypto-js') return g.CryptoJS;
    if (Object.prototype.hasOwnProperty.call(modules, name)) return modules[name];
    throw new Error("Cannot find module '" + name + "' (only crypto-js, cheerio and axios are bundled)");
  };
  g.cheerio = cheerio;
  g.axios = axios;
  g.global = g;
  g.window = g;
  g.self = g;
  g.process = { env: {} };

  const globals = config.globals || {};
  for (const key of Object.keys(globals)) g[key] = globals[key];

  let module = { exports: {} };
  g.__nuvio = Object.freeze({
    load(factory) {
      module = { exports: {} };
      factory.call(module.exports, module, module.exports, g.require, id + '.js', '');
    },
    run(tmdbId, mediaType, season, episode, callback) {
      const entry =
        (module.exports && module.exports.getStreams) ||
        (module.exports && module.exports.default && module.exports.default.getStreams) ||
        (typeof module.exports === 'function' ? module.exports : null);
      if (typeof entry !== 'function') {
        callback('the provider exports no getStreams(tmdbId, mediaType, season, episode)', null);
        return;
      }
      let done = false;
      const finish = function (error, value) {
        if (done) return;
        done = true;
        callback(error, value);
      };
      try {
        // Movies get undefined (not null) for season and episode, as in the Nuvio app.
        const s = season == null ? undefined : season;
        const e = episode == null ? undefined : episode;
        Promise.resolve(entry(String(tmdbId), String(mediaType), s, e)).then(
          function (streams) {
            if (streams == null) {
              finish(null, '[]');
              return;
            }
            if (!Array.isArray(streams)) {
              finish('getStreams resolved to ' + typeof streams + ', not an array', null);
              return;
            }
            try {
              finish(null, JSON.stringify(streams));
            } catch (e) {
              finish('the streams could not be read: ' + show(e), null);
            }
          },
          function (error) {
            finish(error && error.message ? String(error.message) : show(error), null);
          },
        );
      } catch (e) {
        finish(e && e.message ? String(e.message) : show(e), null);
      }
    },
  });
})(globalThis.__native, globalThis.__nuvioConfig);
delete globalThis.__native;
delete globalThis.__nuvioConfig;
