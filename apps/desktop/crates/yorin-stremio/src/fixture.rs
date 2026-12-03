//! Debug builds only: an add-on answered in-process at [`MANIFEST_URL`], for trying the stream picker without a real
//! stream add-on. Its streams are public test videos (Mux's HLS test stream and Blender's open films), a YouTube
//! trailer, an external link and two torrents: Sintel (a legal Blender torrent, for trying torrent streaming) and a dead
//! one (for failover); both stay hidden unless torrent streaming is on. The app should only wire it in debug builds.

use std::{sync::Arc, time::Duration};

use crate::client::{BoxFuture, Fetch};

pub const BASE: &str = "https://fixture.yorin.invalid";
pub const MANIFEST_URL: &str = "https://fixture.yorin.invalid/manifest.json";

pub const MANIFEST_JSON: &str = r#"{"id":"dev.yorin.fixture","version":"1.0.0","name":"Test Streams",
 "description":"Debug builds only: public test videos for trying the stream picker.",
 "resources":["stream"],"types":["movie","series"],"idPrefixes":["tt"],"catalogs":[],
 "behaviorHints":{"configurable":false}}"#;

pub const STREAMS_JSON: &str = r#"{"streams":[
  {"name":"Test Streams\n1080p","title":"Big Buck Bunny · adaptive HLS\nMux test stream",
   "url":"https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8",
   "behaviorHints":{"bingeGroup":"fixture-hls","notWebReady":true}},
  {"name":"Test Streams\n720p","title":"Tears of Steel · MP4",
   "url":"https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/TearsOfSteel.mp4",
   "behaviorHints":{"bingeGroup":"fixture-mp4","filename":"TearsOfSteel.mp4","videoSize":185765954,
     "proxyHeaders":{"request":{"User-Agent":"Yorin"}}}},
  {"name":"Test Streams\n480p","title":"Sintel · MP4",
   "url":"https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/Sintel.mp4"},
  {"title":"Big Buck Bunny trailer","ytId":"aqz-KE-bpKQ"},
  {"title":"Open the film's site","externalUrl":"https://peach.blender.org/"},
  {"name":"Test Streams\nP2P 1080p","title":"Sintel (2010) · Blender open movie\n👤 25 💾 129 MB",
   "infoHash":"08ada5a7a6183aae1e09d831df6748d566095a10",
   "sources":["tracker:udp://tracker.opentrackr.org:1337/announce","dht:08ada5a7a6183aae1e09d831df6748d566095a10"]},
  {"name":"Test Streams\nP2P","title":"Dead torrent (tries failover)","infoHash":"0000000000000000000000000000000000000002","fileIdx":0}
]}"#;

/// The answer for a fixture URL (manifest, streams for any `tt` id, else 404); `None` for any other URL.
pub fn response(url: &str) -> Option<(u16, Vec<u8>)> {
    let path = url.strip_prefix(BASE)?;
    let path = path.split('?').next().unwrap_or(path);
    if path == "/manifest.json" {
        return Some((200, MANIFEST_JSON.as_bytes().to_vec()));
    }
    let parts: Vec<&str> = path.split('/').filter(|p| !p.is_empty()).collect();
    if parts.first() == Some(&"stream") && parts.len() >= 3 && parts[2].starts_with("tt") {
        return Some((200, STREAMS_JSON.as_bytes().to_vec()));
    }
    Some((404, vec![]))
}

/// Wraps a fetcher so fixture URLs are answered in-process.
pub struct FixtureFetch(pub Arc<dyn Fetch>);

impl Fetch for FixtureFetch {
    fn get(&self, url: &str, timeout: Duration) -> BoxFuture<Result<(u16, Vec<u8>), String>> {
        match response(url) {
            Some(r) => Box::pin(async move { Ok(r) }),
            None => self.0.get(url, timeout),
        }
    }
}
