// Synthetic SkyStream plugin for Yorin's tests: magnet links as the item's own streams (no loadStreams call).
(function () {
  function search(query, cb) {
    http_get("https://torrent.sky.example.test/api?query=" + encodeURIComponent(query)).then(function (res) {
      const list = JSON.parse(res.body);
      cb({
        success: true,
        data: list.map(function (t) {
          return new MultimediaItem({
            title: t.title,
            url: "https://torrent.sky.example.test/t/" + t.hash,
            posterUrl: "",
            type: "movie",
            year: t.year,
          });
        }),
      });
    });
  }

  function load(url, cb) {
    const hash = url.split("/t/")[1];
    cb({
      success: true,
      data: new MultimediaItem({
        title: "Example Movie",
        url: url,
        posterUrl: "",
        type: "movie",
        year: 2020,
        streams: [
          new StreamResult({
            url:
              "magnet:?xt=urn:btih:" +
              hash +
              "&dn=Example.Movie&tr=" +
              encodeURIComponent("udp://tracker.example.test:1337/announce"),
            source: "1080p · 1.4 GB",
            quality: "1080p",
          }),
        ],
      }),
    });
  }

  globalThis.search = search;
  globalThis.load = load;
})();
