// Synthetic provider for Yorin's Nuvio-format tests: never answers (a pending promise and a far timer). The host's
// time limit must end it.
function getStreams() {
  return new Promise(function (resolve) {
    setTimeout(function () {
      resolve([{ name: "Too late", url: "https://cdn.example.test/late.mp4" }]);
    }, 3600000);
  });
}

module.exports = { getStreams };
