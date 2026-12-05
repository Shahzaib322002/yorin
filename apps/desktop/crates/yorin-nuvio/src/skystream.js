// Yorin's adapter for SkyStream-format plugins (docs/CLOUDSTREAM_SKYSTREAM.md). Runs after the Nuvio prelude and
// crypto-js, as the first part of a provider's code, so it has the prelude's globals (fetch, cheerio, CryptoJS, URL,
// timers). It adds the globals SkyStream plugins call (http_get, parse_html, JSDOM, crypto.decryptAES…) and
// `__yorinSky.provider(manifest, exports)`, which turns the plugin's search, load and loadStreams into a Nuvio
// provider's getStreams(tmdbId, mediaType, season, episode). The title to search for is the run global
// YORIN_TITLE. Written for Yorin; no SkyStream code.
(function () {
  'use strict';
  const g = globalThis;
  if (g.__yorinSky) return;

  // MARK: HTTP

  function headerObject(headers) {
    const out = {};
    if (headers && typeof headers.forEach === 'function') {
      headers.forEach(function (value, name) {
        out[String(name).toLowerCase()] = value;
      });
    }
    return out;
  }

  function cleanHeaders(headers) {
    const out = {};
    if (headers && typeof headers === 'object') {
      for (const key of Object.keys(headers)) {
        const value = headers[key];
        if (value !== undefined && value !== null) out[key] = String(value);
      }
    }
    return out;
  }

  function request(method, url, headers, body) {
    const init = { method: method, headers: cleanHeaders(headers) };
    if (body !== undefined && body !== null) {
      init.body = typeof body === 'string' ? body : JSON.stringify(body);
    }
    return g.fetch(String(url), init).then(function (res) {
      return res.text().then(function (text) {
        return {
          status: res.status,
          statusCode: res.status,
          body: text,
          headers: headerObject(res.headers),
          url: res.url,
        };
      });
    });
  }

  function withCallback(promise, cb) {
    return promise.then(function (res) {
      if (typeof cb === 'function') cb(res);
      return res;
    });
  }

  g.http_get = function (url, headers, cb) {
    if (typeof headers === 'function') {
      cb = headers;
      headers = undefined;
    }
    return withCallback(request('GET', url, headers), cb);
  };
  g.http_post = function (url, headers, body, cb) {
    if (typeof body === 'function') {
      cb = body;
      body = undefined;
    }
    // http_post(url, { headers, body }) as well as http_post(url, headers, body).
    if (
      body === undefined &&
      headers &&
      typeof headers === 'object' &&
      (Object.prototype.hasOwnProperty.call(headers, 'body') ||
        Object.prototype.hasOwnProperty.call(headers, 'headers'))
    ) {
      body = headers.body;
      headers = headers.headers;
    }
    return withCallback(request('POST', url, headers, body), cb);
  };
  g.http_parallel = function (requests) {
    return Promise.all(
      (Array.isArray(requests) ? requests : []).map(function (r) {
        return request(
          String((r && r.method) || 'GET').toUpperCase(),
          r && r.url,
          r && r.headers,
          r && r.body,
        );
      }),
    );
  };
  g._fetch = function (url) {
    return g.http_get(url, {});
  };

  // MARK: HTML

  /// An element's text; a script's or style's is its source (HTML parsers keep it out of text()).
  function textOf(node) {
    const name = node[0] && String(node[0].name || '').toLowerCase();
    if (name === 'script' || name === 'style') return node.html() || '';
    return node.text();
  }

  g.parse_html = function (html, selector, attr) {
    return new Promise(function (resolve) {
      const $ = g.cheerio.load(String(html == null ? '' : html));
      const out = [];
      $(String(selector)).each(function (i, el) {
        const node = $(el);
        const value = attr ? node.attr(String(attr)) : undefined;
        out.push({ text: textOf(node), html: node.html() || '', attr: value == null ? '' : String(value) });
      });
      resolve(out);
    });
  };

  class DomNode {
    constructor($, node) {
      this._$ = $;
      this._node = node;
    }
    get textContent() {
      return textOf(this._node);
    }
    get innerText() {
      return textOf(this._node);
    }
    get innerHTML() {
      return this._node.html() || '';
    }
    get outerHTML() {
      return this._node.toString();
    }
    get tagName() {
      const name = this._node[0] && this._node[0].name;
      return name ? String(name).toUpperCase() : '';
    }
    get className() {
      return this.getAttribute('class') || '';
    }
    get id() {
      return this.getAttribute('id') || '';
    }
    get attributes() {
      return this._node.attr() || {};
    }
    getAttribute(name) {
      const value = this._node.attr(String(name));
      return value == null ? null : String(value);
    }
    hasAttribute(name) {
      return this.getAttribute(name) !== null;
    }
    querySelector(selector) {
      const found = this._node.find(String(selector)).first();
      return found.length ? new DomNode(this._$, found) : null;
    }
    querySelectorAll(selector) {
      const $ = this._$;
      return this._node
        .find(String(selector))
        .toArray()
        .map(function (el) {
          return new DomNode($, $(el));
        });
    }
  }

  class DomDocument extends DomNode {
    constructor(html) {
      const $ = g.cheerio.load(String(html == null ? '' : html));
      super($, $.root());
    }
    get body() {
      return this.querySelector('body');
    }
    get head() {
      return this.querySelector('head');
    }
    get title() {
      const t = this.querySelector('title');
      return t ? t.textContent : '';
    }
  }

  g.JSDOM = class JSDOM {
    constructor(html) {
      this.window = { document: new DomDocument(html) };
    }
    waitForInit() {
      return Promise.resolve(this);
    }
  };
  g.parseHtml = function (html) {
    return Promise.resolve(new DomDocument(html));
  };

  // MARK: crypto

  function base64Words(text) {
    let s = String(text == null ? '' : text).replace(/\s+/g, '');
    while (s.length % 4 !== 0) s += '=';
    return g.CryptoJS.enc.Base64.parse(s);
  }
  const cryptoObject = g.crypto || {};
  cryptoObject.decryptAES = function (data, key, iv, options) {
    const mode = String((options && options.mode) || 'cbc').toLowerCase();
    if (mode === 'gcm') throw new Error('AES-GCM is not supported in Yorin');
    const C = g.CryptoJS;
    const decrypted = C.AES.decrypt(
      C.lib.CipherParams.create({ ciphertext: base64Words(data) }),
      base64Words(key),
      {
        iv: base64Words(iv),
        mode: C.mode.CBC,
        padding: C.pad.Pkcs7,
      },
    );
    return decrypted.toString(C.enc.Utf8);
  };
  cryptoObject.pbkdf2 = function (password, salt, iterations, keyLength) {
    const C = g.CryptoJS;
    const key = C.PBKDF2(String(password), base64Words(salt), {
      keySize: (keyLength || 32) / 4,
      iterations: iterations || 10000,
      hasher: C.algo.SHA256,
    });
    return key.toString(C.enc.Base64);
  };
  g.crypto = cryptoObject;

  // MARK: P.A.C.K.E.R.

  function unbase(word, radix) {
    const alphabet = '0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ';
    if (radix <= 36) return parseInt(word, radix);
    let n = 0;
    for (let i = 0; i < word.length; i++) {
      const digit = alphabet.indexOf(word.charAt(i));
      if (digit < 0 || digit >= radix) return NaN;
      n = n * radix + digit;
    }
    return n;
  }

  g.getAndUnpack = function (code) {
    const text = String(code == null ? '' : code);
    const m =
      /}\s*\(\s*'((?:[^'\\]|\\.)*)'\s*,\s*(\d+)\s*,\s*(\d+)\s*,\s*'((?:[^'\\]|\\.)*)'\.split\('\|'\)/.exec(
        text,
      );
    if (!m) return text;
    const payload = m[1].replace(/\\'/g, "'").replace(/\\\\/g, '\\');
    const radix = parseInt(m[2], 10);
    const count = parseInt(m[3], 10);
    const words = m[4].split('|');
    if (words.length < count) return text;
    return payload.replace(/\b\w+\b/g, function (word) {
      const i = unbase(word, radix);
      return !isNaN(i) && i < words.length && words[i] ? words[i] : word;
    });
  };

  // MARK: other helpers

  g.nativeRegex = function (text, pattern, group, caseSensitive) {
    const re = new RegExp(String(pattern), caseSensitive === false ? 'gi' : 'g');
    const out = [];
    const s = String(text == null ? '' : text);
    let m;
    while ((m = re.exec(s)) !== null) {
      out.push(m[group || 0] === undefined ? '' : m[group || 0]);
      if (m[0] === '') re.lastIndex++;
    }
    return out;
  };

  function jsonPath(value, path) {
    let current = value;
    for (const part of String(path).split('.')) {
      if (current == null) return null;
      const m = /^([^[\]]*)((?:\[\d+\])*)$/.exec(part);
      if (!m) return null;
      if (m[1]) current = current[m[1]];
      const indexes = m[2].match(/\d+/g) || [];
      for (const index of indexes) {
        if (current == null) return null;
        current = current[parseInt(index, 10)];
      }
    }
    return current === undefined ? null : current;
  }
  g.nativeJsonExtract = function (json, paths) {
    let value;
    try {
      value = typeof json === 'string' ? JSON.parse(json) : json;
    } catch (e) {
      return {};
    }
    const out = {};
    for (const path of Array.isArray(paths) ? paths : []) out[path] = jsonPath(value, path);
    return out;
  };

  const preferences = {};
  g.getPreference = function (key) {
    return Object.prototype.hasOwnProperty.call(preferences, key) ? preferences[key] : null;
  };
  g.setPreference = function (key, value) {
    preferences[key] = value;
  };
  g.registerSettings = function () {};
  g.solveCaptcha = function () {
    return Promise.reject(new Error("Yorin can't show captchas, and this plugin needs one"));
  };
  g.log = function () {
    g.console.log.apply(null, arguments);
  };
  g.CloudStream = {
    getLanguage: function () {
      return 'en';
    },
    getRegion: function () {
      return 'US';
    },
  };

  // MARK: data classes, with SkyStream's defaults

  g.Actor = class Actor {
    constructor(p) {
      Object.assign(this, p);
    }
  };
  g.Trailer = class Trailer {
    constructor(p) {
      Object.assign(this, p);
    }
  };
  g.NextAiring = class NextAiring {
    constructor(p) {
      Object.assign(this, p);
    }
  };
  g.MultimediaItem = class MultimediaItem {
    constructor(p) {
      Object.assign(
        this,
        {
          type: 'movie',
          status: 'unknown',
          playbackPolicy: 'none',
          isAdult: false,
          streams: [],
          syncData: {},
        },
        p,
      );
    }
  };
  g.Episode = class Episode {
    constructor(p) {
      Object.assign(
        this,
        { season: 0, episode: 0, dubStatus: 'none', playbackPolicy: 'none', streams: [] },
        p,
      );
    }
  };
  g.StreamResult = class StreamResult {
    constructor(p) {
      p = p || {};
      this.url = p.url;
      this.source = p.source || 'Auto';
      this.quality = p.quality;
      this.headers = p.headers;
      this.subtitles = p.subtitles;
      this.drmKid = p.drmKid;
      this.drmKey = p.drmKey;
      this.licenseUrl = p.licenseUrl;
    }
  };

  // MARK: calling the plugin

  function failure(res) {
    const message = (res && (res.message || res.errorCode)) || 'the plugin failed';
    return new Error(String(message));
  }

  /// Calls one of the plugin's functions with `args` and a callback, and resolves the data it answers with: the
  /// callback's, or the returned value's (`{ success, data }` or the data itself).
  function call(fn, args) {
    return new Promise(function (resolve, reject) {
      let settled = false;
      const answer = function (res) {
        if (settled) return;
        settled = true;
        if (res && typeof res === 'object' && !Array.isArray(res) && typeof res.success === 'boolean') {
          if (res.success) resolve(res.data);
          else reject(failure(res));
          return;
        }
        resolve(res);
      };
      try {
        const result = fn.apply(null, args.concat([answer]));
        if (result && typeof result.then === 'function') {
          result.then(
            function (value) {
              if (value !== undefined) answer(value);
            },
            function (error) {
              if (settled) return;
              settled = true;
              reject(error);
            },
          );
        } else if (result !== undefined) {
          answer(result);
        }
      } catch (e) {
        if (!settled) {
          settled = true;
          reject(e);
        }
      }
    });
  }

  // MARK: matching

  function normalize(text) {
    let s = String(text == null ? '' : text);
    if (typeof s.normalize === 'function') s = s.normalize('NFKD');
    s = s
      .replace(/[̀-ͯ]/g, '')
      .toLowerCase()
      .replace(/&/g, ' and ')
      .replace(/[^0-9a-zÀ-ɏͰ-ϿЀ-ӿ֐-ۿ฀-๿぀-ヿ㐀-鿿가-힯]+/g, ' ')
      .trim();
    return s.replace(/^(the|a|an) /, '');
  }

  /// A result's title without a trailing year or season marker, and what they say.
  function readTitle(raw) {
    let title = String(raw == null ? '' : raw).trim();
    let year = null;
    let season = null;
    for (let i = 0; i < 2; i++) {
      let m = /[\s([]+((?:19|20)\d{2})[)\]]?\s*$/.exec(title);
      if (m && year === null) {
        year = parseInt(m[1], 10);
        title = title.slice(0, m.index).trim();
        continue;
      }
      m = /[\s(\-:[]+(?:season\s*(\d{1,2})|s(\d{1,2}))[)\]]?\s*$/i.exec(title);
      if (m && season === null) {
        season = parseInt(m[1] || m[2], 10);
        title = title
          .slice(0, m.index)
          .replace(/[\s\-:]+$/, '')
          .trim();
        continue;
      }
      break;
    }
    return { titles: [normalize(raw), normalize(title)], year: year, season: season };
  }

  function number(value) {
    const n = typeof value === 'number' ? value : parseInt(String(value == null ? '' : value), 10);
    return isFinite(n) ? n : null;
  }

  function score(item, want) {
    if (!item || typeof item !== 'object' || !item.url) return null;
    const type = String(item.type || '').toLowerCase();
    if (type === 'livestream' || type === 'other') return null;
    if (want.movie && (type === 'series' || type === 'anime')) return null;
    if (!want.movie && type === 'movie') return null;
    const sync = item.syncData && typeof item.syncData === 'object' ? item.syncData : {};
    const idMatch =
      (want.tmdbId && sync.tmdb != null && String(sync.tmdb) === want.tmdbId) ||
      (want.imdbId && sync.imdb != null && String(sync.imdb) === want.imdbId);
    const read = readTitle(item.title);
    // A title that matches as it is ("Class of 2020") has no year or season marker in it.
    const whole = !!read.titles[0] && want.titles.indexOf(read.titles[0]) >= 0;
    const marker = whole ? null : read.season;
    const year = number(item.year) || (whole ? null : read.year);
    let points = 0;
    if (idMatch) points += 100;
    if (whole || (read.titles[1] && want.titles.indexOf(read.titles[1]) >= 0)) points += 50;
    else if (!idMatch) return null;
    if (want.year && year) {
      const off = Math.abs(want.year - year);
      if (off === 0) points += 20;
      else if (off === 1) points += 10;
      else if (!idMatch) return null;
    }
    if (marker !== null && !want.movie && marker !== want.season) return null;
    return { item: item, points: points, season: marker };
  }

  function list(value) {
    return Array.isArray(value) ? value : [];
  }

  // MARK: streams

  function nuvioStream(s, name, label) {
    if (!s || typeof s !== 'object') return null;
    if (s.drmKid || s.drmKey || s.licenseUrl) return null;
    let url = String(s.url == null ? '' : s.url).trim();
    if (url.indexOf('MAGIC_PROXY_v1') === 0) {
      try {
        url = g.atob(url.slice('MAGIC_PROXY_v1'.length)).trim();
      } catch (e) {
        return null;
      }
    }
    if (!/^(https?:\/\/|magnet:)/i.test(url)) return null;
    const lines = [];
    if (s.source && String(s.source) !== 'Auto') lines.push(String(s.source));
    if (label) lines.push(label);
    let quality = s.quality;
    if (typeof quality === 'number') quality = quality > 0 ? quality + 'p' : undefined;
    else if (quality != null) quality = String(quality);
    const out = { name: name, title: lines.join('\n') || undefined, url: url };
    if (quality) out.quality = quality;
    if (s.headers && typeof s.headers === 'object') out.headers = cleanHeaders(s.headers);
    if (Array.isArray(s.subtitles)) {
      out.subtitles = s.subtitles
        .filter(function (t) {
          return t && typeof t.url === 'string';
        })
        .map(function (t) {
          return { url: t.url, lang: t.lang || t.language, label: t.label || t.name };
        });
    }
    return out;
  }

  function episodeFor(item, want, marker) {
    const episodes = list(item.episodes);
    if (want.movie) return episodes[0] || null;
    const seasonless =
      marker !== null ||
      episodes.every(function (e) {
        return !number(e && e.season);
      });
    for (const e of episodes) {
      if (!e || number(e.episode) !== want.episode) continue;
      if (seasonless || number(e.season) === want.season) return e;
    }
    return null;
  }

  function provider(manifest, exportsOf) {
    const name = String((manifest && manifest.name) || 'SkyStream');
    function fn(key) {
      const local = exportsOf()[key];
      if (typeof local === 'function') return local;
      return typeof g[key] === 'function' ? g[key] : null;
    }

    async function streamsOf(match, want) {
      const load = fn('load');
      let item = match.item;
      if (load) {
        const loaded = await call(load, [String(item.url)]);
        if (loaded && typeof loaded === 'object') item = Object.assign({}, match.item, loaded);
      }
      const year = number(item.year);
      let label = String(item.title || match.item.title || '').trim();
      if (year && label.indexOf(String(year)) < 0) label += ' (' + year + ')';
      let raw = null;
      let url = null;
      if (want.movie) {
        const first = episodeFor(item, want, null);
        if (list(item.streams).length) raw = item.streams;
        else if (first && list(first.streams).length) raw = first.streams;
        else url = (first && first.url) || item.url;
      } else {
        const e = episodeFor(item, want, match.season);
        if (!e) return [];
        if (list(e.streams).length) raw = e.streams;
        else url = e.url;
      }
      if (raw === null) {
        const loadStreams = fn('loadStreams');
        if (!loadStreams || !url) return [];
        raw = list(await call(loadStreams, [String(url)]));
      }
      const out = [];
      for (const s of raw) {
        const stream = nuvioStream(s, name, label);
        if (stream) out.push(stream);
      }
      return out;
    }

    return {
      getStreams: async function (tmdbId, mediaType, season, episode) {
        const t = g.YORIN_TITLE;
        if (!t || typeof t !== 'object' || !String(t.title || '').trim()) {
          throw new Error("Yorin needs the title's name to search this plugin");
        }
        const search = fn('search');
        if (!search) throw new Error('This plugin has no search');
        const want = {
          movie: String(mediaType) === 'movie',
          season: number(season) || 1,
          episode: number(episode) || 1,
          year: number(t.year),
          tmdbId: t.tmdbId != null ? String(t.tmdbId) : tmdbId != null ? String(tmdbId) : null,
          imdbId: t.imdbId != null ? String(t.imdbId) : null,
          titles: [],
        };
        const queries = [];
        for (const q of [t.title, t.originalTitle]) {
          const n = normalize(q);
          if (n && want.titles.indexOf(n) < 0) {
            want.titles.push(n);
            queries.push(String(q).trim());
          }
        }
        const found = [];
        let firstError = null;
        for (const q of queries) {
          let results;
          try {
            results = list(await call(search, search.length >= 3 ? [q, 1] : [q]));
          } catch (e) {
            firstError = firstError || e;
            continue;
          }
          results.forEach(function (item) {
            const s = score(item, want);
            if (s && !found.some((f) => f.item.url === item.url)) found.push(s);
          });
        }
        if (!found.length && firstError) throw firstError;
        // Best first; a tie keeps the plugin's order.
        const ranked = found
          .map(function (f, i) {
            return { f: f, i: i };
          })
          .sort(function (a, b) {
            return b.f.points - a.f.points || a.i - b.i;
          })
          .map(function (x) {
            return x.f;
          });
        let lastError = null;
        for (const match of ranked.slice(0, 3)) {
          try {
            const streams = await streamsOf(match, want);
            if (streams.length) return streams;
          } catch (e) {
            lastError = e;
          }
        }
        if (lastError) throw lastError;
        return [];
      },
    };
  }

  g.__yorinSky = Object.freeze({ provider: provider });
})();
