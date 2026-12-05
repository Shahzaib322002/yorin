// Synthetic provider for Yorin's Nuvio-format tests: a JSON API, request headers, TMDB_API_KEY and SCRAPER_ID.
const API = "https://api.example.test";

async function getStreams(tmdbId, mediaType, season, episode) {
  const path = mediaType === "tv" ? "/tv/" + tmdbId + "/" + season + "/" + episode : "/movie/" + tmdbId;
  const params = new URLSearchParams({ key: typeof TMDB_API_KEY === "undefined" ? "none" : TMDB_API_KEY });
  const res = await fetch(API + path + "?" + params.toString(), {
    headers: { Accept: "application/json", "X-Fixture": "nuvio" },
  });
  if (!res.ok) {
    throw new Error("API answered " + res.status);
  }
  const data = await res.json();
  console.log("[" + SCRAPER_ID + "] " + data.sources.length + " sources");
  return data.sources.map(function (s) {
    return {
      name: "Example JSON " + s.res,
      title: data.title + "\n" + s.label,
      url: s.file,
      quality: s.res,
      size: s.size,
      headers: { Referer: "https://embed.example.test/", "User-Agent": "Mozilla/5.0 (fixture)", Range: "bytes=0-" },
      provider: "example-json",
    };
  });
}

if (typeof module !== "undefined" && module.exports) {
  module.exports = { getStreams };
} else {
  global.getStreams = getStreams;
}
