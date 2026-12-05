// Synthetic SkyStream plugin for Yorin's tests: a JSON API through http_get with a header, callbacks, ids in
// syncData, episodes with seasons, a MAGIC_PROXY_v1 link, and a DRM and a magic_m3u8 stream (both dropped).
(function () {
  const HEADERS = { "X-Sky-Key": "fixture", Accept: "application/json" };

  function api(path) {
    return http_get(manifest.baseUrl + path, HEADERS).then(function (res) {
      if (res.status !== 200) throw new Error("API answered " + res.status);
      return JSON.parse(res.body);
    });
  }

  function item(t) {
    return new MultimediaItem({
      title: t.title,
      url: manifest.baseUrl + "/title/" + t.id,
      posterUrl: "https://img.example.test/" + t.id + ".jpg",
      type: t.kind,
      year: t.year,
      syncData: t.tmdb ? { tmdb: t.tmdb, imdb: t.imdb } : {},
    });
  }

  function search(query, cb) {
    api("/search?q=" + encodeURIComponent(query))
      .then(function (json) {
        cb({ success: true, data: json.results.map(item) });
      })
      .catch(function (e) {
        cb({ success: false, errorCode: "SITE_OFFLINE", message: String(e.message || e) });
      });
  }

  function load(url, cb) {
    const id = url.split("/title/")[1];
    api("/title/" + id).then(
      function (t) {
        const out = item(t);
        out.episodes = t.episodes.map(function (e) {
          return new Episode({
            name: "Episode " + e.episode,
            url: manifest.baseUrl + "/streams/" + e.id,
            season: e.season,
            episode: e.episode,
          });
        });
        cb({ success: true, data: out });
      },
      function (e) {
        cb({ success: false, errorCode: "PARSE_ERROR", message: String(e.message || e) });
      },
    );
  }

  function loadStreams(url, cb) {
    http_get(url, HEADERS, function (res) {
      const json = JSON.parse(res.body);
      cb({
        success: true,
        data: json.streams.map(function (s) {
          if (s.drm) return new StreamResult({ url: s.file, source: s.label, drmKid: "00112233", licenseUrl: s.drm });
          if (s.playlist) return new StreamResult({ url: "magic_m3u8:" + btoa(s.playlist), source: s.label });
          if (s.proxied) {
            return new StreamResult({ url: "MAGIC_PROXY_v1" + btoa(s.proxied), source: s.label, quality: s.quality });
          }
          return new StreamResult({
            url: s.file,
            source: s.label,
            quality: s.quality,
            headers: s.referer ? { Referer: s.referer } : undefined,
            subtitles: (s.subs || []).map(function (t) {
              return { url: t.file, lang: t.lang, label: t.label };
            }),
          });
        }),
      });
    });
  }

  globalThis.search = search;
  globalThis.load = load;
  globalThis.loadStreams = loadStreams;
})();
