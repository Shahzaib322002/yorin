// Synthetic test extension for the manga JS host runtime (host API 2). Hand-written, not a real site:
// it only talks to https://manga.example.test, which the tests answer from fixtures/.
"use strict";
var __extension = (function () {
  var BASE = "https://manga.example.test";
  var FILTERS = [
    { type: "select", name: "Sort", values: ["Popular", "Newest"], state: 0 },
    { type: "select", name: "Status", values: ["Any", "Ongoing", "Completed"], state: 0 },
  ];
  var SORT = ["popular", "newest"];
  var STATUS = ["any", "ongoing", "completed"];

  function headers() {
    return { Referer: BASE + "/", "X-Test-Client": "yorin-tests" };
  }

  function request(index, url, extra) {
    var payload = {
      source: index,
      url: url,
      method: "GET",
      headers: Object.assign(headers(), extra || {}),
      body: null,
      bodyBase64: null,
      fetch: null,
      initiator: null,
      cookies: [],
      rateLimit: null,
      ensureSuccess: true,
      responseType: "text",
    };
    return new Promise(function (resolve, reject) {
      __host.http(JSON.stringify(payload), function (error, json) {
        if (error !== null && error !== undefined) reject(new Error(String(error)));
        else resolve(JSON.parse(json));
      });
    });
  }

  function html(index, url) {
    return request(index, url).then(function (response) {
      return __host.parseHtml(response.body, response.url || url);
    });
  }

  function cards(doc) {
    return doc.select("div.card").map(function (card) {
      var link = card.selectFirst("a.title");
      var img = card.selectFirst("img");
      return {
        url: link.attr("href"),
        title: link.text().trim(),
        thumbnail_url: img ? img.absUrl("src") : null,
        status: 0,
        update_strategy: 0,
        initialized: false,
      };
    });
  }

  function listPage(doc) {
    return { mangas: cards(doc), hasNextPage: Boolean(doc.selectFirst("a.next")) };
  }

  function stateOf(filters, name, fallback) {
    for (var i = 0; i < filters.length; i++) {
      var f = filters[i];
      if (f && f.name === name && typeof f.state === "number") return f.state;
    }
    return fallback;
  }

  function statusOf(text) {
    var t = String(text || "").toLowerCase();
    if (t.indexOf("ongoing") >= 0) return 1;
    if (t.indexOf("completed") >= 0) return 2;
    return 0;
  }

  var methods = {
    getPopularManga: function (index, args) {
      return html(index, BASE + "/browse?sort=popular&page=" + args[0]).then(listPage);
    },
    getLatestUpdates: function (index, args) {
      return request(index, BASE + "/api/latest?page=" + args[0]).then(function (response) {
        var data = JSON.parse(response.body);
        return {
          mangas: data.items.map(function (item) {
            return { url: "/manga/" + item.slug, title: item.name, thumbnail_url: item.cover, status: 0, update_strategy: 0, initialized: false };
          }),
          hasNextPage: data.hasMore === true,
        };
      });
    },
    getSearchManga: function (index, args) {
      var filters = Array.isArray(args[2]) ? args[2] : [];
      var url =
        BASE + "/search?q=" + encodeURIComponent(args[1] || "") +
        "&sort=" + SORT[stateOf(filters, "Sort", 0)] +
        "&status=" + STATUS[stateOf(filters, "Status", 0)] +
        "&page=" + args[0];
      return html(index, url).then(listPage);
    },
    getFilterList: function () {
      return FILTERS;
    },
    getMangaUpdate: function (index, args) {
      var manga = args[0];
      return html(index, BASE + manga.url).then(function (doc) {
        var info = doc.selectFirst("div.info");
        var out = {
          manga: {
            url: manga.url,
            title: info.selectFirst("h1").text().trim(),
            author: info.selectFirst(".author").text().trim(),
            artist: info.selectFirst(".artist").text().trim(),
            description: info.selectFirst(".description").text().trim(),
            genre: info.select(".genres a").map(function (a) { return a.text().trim(); }).join(", "),
            status: statusOf(info.selectFirst(".status").text()),
            thumbnail_url: info.selectFirst("img.cover").absUrl("src"),
            update_strategy: 0,
            initialized: true,
          },
          chapters: [],
        };
        if (args[3]) {
          out.chapters = doc.select("ul.chapters li").map(function (li) {
            var a = li.selectFirst("a");
            var group = li.selectFirst(".group");
            return {
              url: a.attr("href"),
              name: a.text().trim(),
              date_upload: Date.parse(li.attr("data-date")) || 0,
              chapter_number: parseFloat(li.attr("data-number")),
              scanlator: group ? group.text().trim() : null,
            };
          });
        }
        return out;
      });
    },
    getPageList: function (index, args) {
      return html(index, BASE + args[0].url).then(function (doc) {
        var images = doc.select("div.reader img");
        if (images.length) {
          return images.map(function (img, i) {
            return { index: i, url: "", imageUrl: img.absUrl("data-src") };
          });
        }
        // Paged chapters list one link per page; getImageUrl resolves each.
        return doc.select("div.reader a.page").map(function (a, i) {
          return { index: i, url: a.attr("href"), imageUrl: null };
        });
      });
    },
    getImageUrl: function (index, args) {
      return html(index, BASE + args[0].url).then(function (doc) {
        return doc.selectFirst("img#page").absUrl("src");
      });
    },
    getImageRequest: function (index, args) {
      return Promise.resolve({ url: args[0].imageUrl || "", headers: headers() });
    },
  };

  return {
    default: {
      api: 2,
      sources: [{ name: "Test Source", lang: "en", headers: { "X-Test-Client": "yorin-tests" } }],
      describe: function (index) {
        return JSON.stringify({
          name: "Test Source",
          lang: "en",
          baseUrl: BASE,
          supportsLatest: true,
          versionId: 1,
          id: null,
          client: { userAgent: null, headers: {}, rateLimits: [] },
          preferences: [],
          hasImageTransform: false,
        });
      },
      invoke: function (index, method, argumentsJSON, callback) {
        var call = methods[method];
        if (index !== 0 || !call) {
          callback("Unknown call " + method + " on source " + index, null);
          return;
        }
        Promise.resolve()
          .then(function () { return call(index, JSON.parse(argumentsJSON)); })
          .then(
            function (result) { callback(null, JSON.stringify(result === undefined ? null : result)); },
            function (error) { callback("Test Source " + method + " failed: " + (error && error.message ? error.message : String(error)), null); }
          );
      },
      rateLimitFor: function () {
        return null;
      },
      cookiesFor: function () {
        return "[]";
      },
    },
  };
})();
