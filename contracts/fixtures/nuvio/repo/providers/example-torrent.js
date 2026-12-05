// Synthetic provider for Yorin's Nuvio-format tests: torrents, as a magnet link and as a bare info hash. No network.
function getStreams(tmdbId, mediaType, season, episode) {
  if (mediaType !== "movie" || season !== undefined || episode !== undefined) {
    return Promise.resolve([]);
  }
  return Promise.resolve([
    {
      name: "Example Torrent",
      title: "Example.Movie.2020.1080p.WEB.x264\n👤 42 💾 2.1 GB",
      url:
        "magnet:?xt=urn:btih:0123456789ABCDEF0123456789ABCDEF01234567&dn=Example.Movie" +
        "&tr=udp%3A%2F%2Ftracker.example.test%3A1337%2Fannounce",
      quality: "1080p",
      size: "2.1 GB",
      seeders: 42,
    },
    {
      name: "Example Torrent",
      title: "Example.Movie.2020.2160p.WEB.HDR",
      infoHash: "89abcdef0123456789abcdef0123456789abcdef",
      fileIdx: 1,
      quality: "4K",
    },
  ]);
}

module.exports = { getStreams };
