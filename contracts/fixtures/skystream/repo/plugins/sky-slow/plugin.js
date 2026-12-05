// Synthetic SkyStream plugin for Yorin's tests: never answers.
function search(query, cb) {
  setTimeout(function () {}, 60000);
}
