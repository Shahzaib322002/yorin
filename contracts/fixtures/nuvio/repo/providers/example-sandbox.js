// Synthetic provider for Yorin's Nuvio-format tests: reports what the sandbox lets it see, as one stream whose
// title is the JSON of the probes. Every probe must come out as written in cases.json.
async function probe(fn) {
  try {
    return String(await fn());
  } catch (e) {
    return "threw";
  }
}

async function getStreams(tmdbId, mediaType, season, episode) {
  const probes = {
    args: [typeof tmdbId, mediaType, String(season), String(episode)].join(","),
    fs: await probe(() => require("fs")),
    childProcess: await probe(() => require("child_process")),
    unknownModule: await probe(() => require("left-pad")),
    cryptoJs: await probe(() => typeof require("crypto-js").AES.decrypt),
    cheerio: await probe(() => typeof require("cheerio").load),
    processVersions: typeof process === "undefined" ? "undefined" : typeof process.versions,
    std: typeof std,
    os: typeof os,
    native: typeof __native,
    loopback: await probe(() => fetch("http://127.0.0.1:9/").then((r) => r.status)),
    privateNet: await probe(() => fetch("http://192.168.1.1/").then((r) => r.status)),
    fileUrl: await probe(() => fetch("file:///etc/hosts").then((r) => r.status)),
    globals: [typeof fetch, typeof atob, typeof URL, typeof setTimeout, typeof CryptoJS, typeof globalThis.crypto.getRandomValues].join(","),
    tmdbKey: typeof TMDB_API_KEY === "undefined" ? "unset" : "set",
    scraperId: typeof SCRAPER_ID === "undefined" ? "unset" : SCRAPER_ID,
    settings: JSON.stringify(typeof SCRAPER_SETTINGS === "undefined" ? null : SCRAPER_SETTINGS),
  };
  return [{ name: "Sandbox", title: JSON.stringify(probes), url: "https://cdn.example.test/ok.mp4" }];
}

module.exports = { getStreams };
