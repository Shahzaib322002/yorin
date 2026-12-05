// Synthetic provider for Yorin's Nuvio-format tests: one good stream among things that can't play.
function getStreams() {
  return [
    null,
    42,
    "https://cdn.example.test/string.mp4",
    { name: "Script", url: "javascript:alert(1)" },
    { name: "File", url: "file:///etc/hosts" },
    { name: "No URL" },
    { name: "Object", url: {}, title: "[object Object]" },
    { name: "Good", title: "[object Object]", url: { url: "https://cdn.example.test/good.mp4" }, quality: "720p" },
  ];
}

module.exports = { getStreams };
