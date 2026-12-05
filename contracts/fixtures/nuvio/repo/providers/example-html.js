// Synthetic provider for Yorin's Nuvio-format tests: an HTML page read with cheerio, CryptoJS (MD5, AES with a
// passphrase, AES-CBC with a key and IV, HMAC), atob, URL and a timer. Written in the bundled CommonJS style
// (no async/await), as repositories ship providers built for older engines.
var cheerio = require("cheerio-without-node-native");
var CryptoJS = require("crypto-js");

var BASE = "https://embed.example.test";

function delay(ms) {
  return new Promise(function (resolve) {
    setTimeout(resolve, ms);
  });
}

function getStreams(tmdbId, mediaType, season, episode) {
  var url = new URL("/watch", BASE);
  url.searchParams.set("id", CryptoJS.MD5(String(tmdbId)).toString());
  url.searchParams.set("type", mediaType);
  if (mediaType === "series") {
    url.searchParams.set("s", String(season));
    url.searchParams.set("e", String(episode));
    url.searchParams.set("sig", CryptoJS.HmacSHA1(tmdbId + ":" + season + ":" + episode, "k").toString(CryptoJS.enc.Hex));
  }
  return delay(10)
    .then(function () {
      return fetch(url.toString(), { headers: { Referer: BASE + "/" } });
    })
    .then(function (res) {
      return res.text();
    })
    .then(function (html) {
      var $ = cheerio.load(html);
      var title = $("h1.title").first().text().trim();
      var streams = [];
      $(".servers li.server").each(function (i, el) {
        var item = $(el);
        var kind = item.attr("data-kind");
        var label = item.find(".label").text().trim();
        var quality = item.data("quality");
        var link = null;
        if (kind === "aes-pass") {
          var payload = JSON.parse(CryptoJS.AES.decrypt(item.attr("data-payload"), "fixture-passphrase").toString(CryptoJS.enc.Utf8));
          link = payload.file;
        } else if (kind === "aes-cbc") {
          var key = CryptoJS.enc.Utf8.parse("0123456789abcdef0123456789abcdef");
          var iv = CryptoJS.enc.Utf8.parse("abcdef9876543210");
          link = CryptoJS.AES.decrypt(item.attr("data-payload"), key, {
            iv: iv,
            mode: CryptoJS.mode.CBC,
            padding: CryptoJS.pad.Pkcs7,
          }).toString(CryptoJS.enc.Utf8);
        } else if (kind === "b64") {
          link = atob(item.attr("data-payload"));
        }
        if (!link) return;
        streams.push({
          name: "Example HTML",
          title: title + " · " + label,
          url: link,
          quality: String(quality),
          headers: { Origin: BASE, Referer: BASE + "/" },
        });
      });
      return streams;
    });
}

module.exports = { getStreams: getStreams };
