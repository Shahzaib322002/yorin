// Synthetic SkyStream plugin for Yorin's tests, in the shape esbuild bundles TypeScript plugins: an IIFE whose
// exports are copied onto globalThis. It returns promises instead of calling back, and scrapes HTML with
// parse_html, parseHtml and JSDOM, unpacks a P.A.C.K.E.R. script and decrypts AES-CBC with crypto.decryptAES.
var PluginModule = (() => {
  var __defProp = Object.defineProperty;
  var __export = (target, all) => {
    for (var name in all) __defProp(target, name, { get: all[name], enumerable: true });
  };
  var src_exports = {};
  __export(src_exports, {
    load: () => load,
    loadStreams: () => loadStreams,
    search: () => search,
  });

  var IV = "eW9yaW4tZml4dHVyZS1pdg==";

  async function page(url) {
    const res = await http_get(url, { "User-Agent": "SkyFixture/1.0" });
    if (res.status !== 200) throw new Error("HTTP " + res.status + " for " + url);
    return res.body;
  }

  async function search(query) {
    const html = await page(manifest.baseUrl + "/?s=" + encodeURIComponent(query));
    const links = await parse_html(html, ".item a", "href");
    const doc = await parseHtml(html);
    const items = doc.querySelectorAll(".item").map((el, i) => {
      return new MultimediaItem({
        title: el.querySelector("a").textContent.trim(),
        url: new URL(links[i].attr, manifest.baseUrl).href,
        posterUrl: "",
        type: el.querySelector(".type").textContent.trim(),
      });
    });
    return { success: true, data: items };
  }

  async function load(url) {
    const dom = new JSDOM(await page(url));
    await dom.waitForInit();
    const doc = dom.window.document;
    return {
      success: true,
      data: new MultimediaItem({
        title: doc.querySelector("h1.title").textContent,
        url: url,
        posterUrl: "",
        type: "movie",
        year: parseInt(doc.querySelector(".year").textContent, 10),
        episodes: [new Episode({ name: "Full Movie", url: url, season: 1, episode: 1 })],
      }),
    };
  }

  async function loadStreams(url) {
    const doc = (await new JSDOM(await page(url)).waitForInit()).window.document;
    const packed = doc
      .querySelectorAll("script")
      .map((s) => s.textContent)
      .find((text) => text.indexOf("eval(function(p,a,c,k,e,d)") >= 0);
    const code = getAndUnpack(packed);
    const file = /file="([^"]+)"/.exec(code)[1];
    const key = /key="([^"]+)"/.exec(code)[1];
    const master = await crypto.decryptAES(file, key, IV);
    return {
      success: true,
      data: [
        new StreamResult({ url: master, source: "Packed", quality: "Auto", headers: { Referer: manifest.baseUrl + "/" } }),
        new StreamResult({ url: "https://cdn.sky.example.test/html/backup.mp4", source: "Backup", quality: 480 }),
      ],
    };
  }

  return src_exports;
})();
Object.assign(globalThis, PluginModule);
