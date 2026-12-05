// Synthetic SkyStream plugin for Yorin's tests: answers with a failure.
async function search(query, cb) {
  cb({ success: false, errorCode: "SITE_OFFLINE", message: "The site is offline" });
}
async function load(url, cb) {
  cb({ success: false, errorCode: "SITE_OFFLINE", message: "The site is offline" });
}
async function loadStreams(url, cb) {
  cb({ success: false, errorCode: "SITE_OFFLINE", message: "The site is offline" });
}
