// Synthetic provider for Yorin's Nuvio-format tests: the API has nothing, the provider throws.
async function getStreams(tmdbId, mediaType) {
  const res = await fetch("https://api.example.test/missing/" + tmdbId);
  if (!res.ok) {
    throw new Error("Not found (" + res.status + ")");
  }
  return [];
}

module.exports = { getStreams };
