// Synthetic provider for Yorin's Nuvio-format tests: a synchronous endless loop. The host must interrupt it.
function getStreams() {
  var n = 0;
  for (;;) {
    n++;
  }
}

module.exports = { getStreams };
