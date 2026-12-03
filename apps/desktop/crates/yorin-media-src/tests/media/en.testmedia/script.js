// Synthetic media source for the media runtime tests. Hand-written, not a real site: it only talks to
// *.media.example.test, which the tests answer from fixtures/.
// SDK format: everything hangs off __mediaExtension.
var __mediaExtension = (function () {
  var DEFAULT_BASE = "https://media.example.test";
  var NAME = "Test Media";

  function sid() {
    return typeof __SOURCE_ID !== "undefined" && __SOURCE_ID ? String(__SOURCE_ID) : "testmedia";
  }

  /** The `baseUrl` setting when it is a URL, else the default. */
  function base() {
    var bag = (typeof __settings !== "undefined" && __settings && __settings[sid()]) || {};
    var override = String(bag.baseUrl || "").trim().replace(/\/+$/, "");
    return /^https?:\/\/[^/]+/.test(override) ? override : DEFAULT_BASE;
  }

  function hdrs() {
    return { Referer: base() + "/", "X-Test-Client": "yorin-tests" };
  }

  function getText(url) {
    return fetch(url, { headers: hdrs() }).then(function (r) {
      if (!r.ok) throw new Error("HTTP " + r.status + " for " + url);
      return r.text();
    });
  }

  function getJSON(url) {
    return getText(url).then(function (text) {
      return JSON.parse(text);
    });
  }

  function getInfo() {
    return { name: NAME, lang: "en", baseUrl: base(), logo: null, type: "anime", version: "1.0.0" };
  }

  function getSettings() {
    return [{ key: "baseUrl", label: "Site address", type: "text", default: "" }];
  }

  function search(query, page) {
    var q = String(query || "").trim();
    if (!q || Number(page) > 1) return Promise.resolve([]);
    return getJSON(base() + "/api/search?q=" + encodeURIComponent(q)).then(function (data) {
      return data.results.map(function (r) {
        return { id: r.slug, url: r.slug, title: r.title, cover: r.cover, year: String(r.year), type: "TV", sourceId: sid() };
      });
    });
  }

  function getDetail(url) {
    return getJSON(base() + "/api/show/" + encodeURIComponent(url)).then(function (d) {
      return {
        title: d.title,
        url: url,
        cover: d.cover,
        description: d.description,
        status: d.status,
        genres: d.genres,
        malId: d.malId,
        episodes: d.episodes.map(function (e) {
          return { url: "testmedia://sub/" + e.id + "/" + e.number, number: e.number, title: e.title, thumbnail: d.cover };
        }),
      };
    });
  }

  function getEpisodes(url) {
    return getDetail(url).then(function (d) {
      return d.episodes;
    });
  }

  /** Variant playlists of an HLS master: [{quality, url}], highest first as listed. */
  function variants(master, masterUrl) {
    var lines = String(master).split(/\r?\n/);
    var out = [];
    for (var i = 0; i < lines.length; i++) {
      var m = /^#EXT-X-STREAM-INF:.*RESOLUTION=\d+x(\d+)/.exec(lines[i]);
      if (!m) continue;
      for (var j = i + 1; j < lines.length; j++) {
        var uri = lines[j].trim();
        if (!uri || uri.charAt(0) === "#") continue;
        out.push({ quality: m[1] + "p", url: absUrl(uri, masterUrl) });
        break;
      }
    }
    return out;
  }

  function getVideoSources(episodeUrl) {
    var m = /^testmedia:\/\/(sub|dub)\/([^/]+)\/(\d+)$/.exec(String(episodeUrl));
    if (!m || !/^\d+$/.test(m[2])) return Promise.reject(new Error("Test Media: no episode id in " + episodeUrl));
    var kind = m[1];
    var id = m[2];
    var headers = { Referer: base() + "/" };
    return getJSON(base() + "/api/episode/" + id + "/servers").then(function (data) {
      var subtitles = data.subtitles;
      var hls = data.servers[0];
      var encrypted = data.servers[1];
      return getText(hls.url).then(function (master) {
        var out = [{ url: hls.url, quality: "auto", container: "hls", headers: headers, kind: kind, label: hls.name, subtitles: subtitles }];
        variants(master, hls.url).forEach(function (v) {
          out.push({ url: v.url, quality: v.quality, container: "hls", headers: headers, kind: kind, label: hls.name, subtitles: subtitles });
        });
        // The second server hides its file name behind AES-CBC (exercises the native AES bridge).
        return aesDecrypt({ mode: "cbc", keyHex: encrypted.keyHex, ivHex: encrypted.ivHex, dataB64: encrypted.data, padding: "none", output: "hex" })
          .then(function (hex) {
            out.push({
              url: "https://cdn.media.example.test/v/" + id + "/" + hex + ".mp4",
              quality: "720p",
              headers: headers,
              kind: kind,
              label: encrypted.name,
              subtitles: subtitles,
            });
            return out;
          });
      });
    });
  }
  return {
    mediaApi: 1,
    getInfo: getInfo,
    getSettings: getSettings,
    search: search,
    getDetail: getDetail,
    getEpisodes: getEpisodes,
    getVideoSources: getVideoSources,
  };
})();
