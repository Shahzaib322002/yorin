// Synthetic SkyStream plugin for Yorin's tests: sub-providers (a static baseUrl and a dynamic providerId), no
// load(), and episodes without seasons that carry their own streams.
(function () {
  function base() {
    return manifest.providerId
      ? "https://two.sky.example.test/" + encodeURIComponent(manifest.providerId)
      : manifest.baseUrl;
  }

  async function search(query, cb) {
    const res = await http_get(base() + "/find?q=" + encodeURIComponent(query));
    const show = JSON.parse(res.body);
    cb({
      success: true,
      data: [
        new MultimediaItem({
          title: show.title,
          url: base() + "/show",
          posterUrl: "",
          type: "series",
          year: show.year,
          episodes: show.episodes.map(function (e) {
            return new Episode({
              name: "E" + e.e,
              url: e.url,
              season: 0,
              episode: e.e,
              streams: [
                new StreamResult({ url: e.url, source: "Feed " + (manifest.providerId || "one"), quality: 720 }),
              ],
            });
          }),
        }),
      ],
    });
  }

  globalThis.search = search;
})();
