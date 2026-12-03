//! Magnet links from what a Stremio add-on gives: `infoHash`, `fileIdx` and `sources` (`tracker:<url>`,
//! `dht:<hash>`, or bare tracker URLs), plus a short list of public trackers as a fallback.

/// Open public trackers added after the add-on's own (UDP first; the same handful Stremio and WebTorrent use).
pub const PUBLIC_TRACKERS: &[&str] = &[
    "udp://tracker.opentrackr.org:1337/announce",
    "udp://open.stealth.si:80/announce",
    "udp://tracker.torrent.eu.org:451/announce",
    "udp://exodus.desync.com:6969/announce",
    "udp://open.demonii.com:1337/announce",
    "udp://explodie.org:6969/announce",
    "udp://tracker.openbittorrent.com:6969/announce",
    "https://tracker.opentrackr.org:443/announce",
];

/// At most this many trackers go into a magnet (the add-on's first).
pub const MAX_TRACKERS: usize = 24;

/// What a torrent stream needs to start.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TorrentSpec {
    /// 40 lower-case hex characters.
    pub info_hash: String,
    /// The add-on's file index in the torrent (Stremio `fileIdx`), if it gave one.
    pub file_idx: Option<usize>,
    /// The file name the add-on gave (`behaviorHints.filename`), for season packs.
    pub filename: Option<String>,
    /// Season and episode when this is an episode of a show (season packs).
    pub episode: Option<(u32, u32)>,
    /// Tracker URLs, the add-on's first, then [`PUBLIC_TRACKERS`].
    pub trackers: Vec<String>,
    /// A display name for the magnet (`dn`).
    pub name: Option<String>,
}

impl TorrentSpec {
    /// From an add-on's stream fields. `None` when the info hash isn't a valid v1 hash.
    pub fn new(info_hash: &str, file_idx: Option<i64>, sources: &[String]) -> Option<Self> {
        Some(Self {
            info_hash: normalize_info_hash(info_hash)?,
            file_idx: file_idx.and_then(|i| usize::try_from(i).ok()),
            filename: None,
            episode: None,
            trackers: trackers(sources),
            name: None,
        })
    }

    /// The magnet link: `xt`, `dn` and every tracker (`tr`), each percent-encoded.
    pub fn magnet(&self) -> String {
        let mut out = format!("magnet:?xt=urn:btih:{}", self.info_hash);
        if let Some(name) = self.name.as_deref().filter(|n| !n.trim().is_empty()) {
            out.push_str("&dn=");
            out.push_str(&encode(name.trim()));
        }
        for t in &self.trackers {
            out.push_str("&tr=");
            out.push_str(&encode(t));
        }
        out
    }
}

/// 40 hex characters (any case) or 32 base32 characters → lower-case hex; anything else → `None`.
pub fn normalize_info_hash(raw: &str) -> Option<String> {
    let raw = raw.trim();
    let raw = raw
        .strip_prefix("urn:btih:")
        .or_else(|| raw.strip_prefix("URN:BTIH:"))
        .unwrap_or(raw);
    if raw.len() == 40 && raw.chars().all(|c| c.is_ascii_hexdigit()) {
        return Some(raw.to_ascii_lowercase());
    }
    if raw.len() == 32 {
        let bytes = base32(raw)?;
        return Some(bytes.iter().map(|b| format!("{b:02x}")).collect());
    }
    None
}

/// The info hash of a `magnet:` URL (`xt=urn:btih:…`).
pub fn info_hash_of_magnet(url: &str) -> Option<String> {
    let query = url.strip_prefix("magnet:?").or_else(|| url.strip_prefix("MAGNET:?"))?;
    query
        .split('&')
        .filter_map(|kv| kv.split_once('='))
        .filter(|(k, _)| k.eq_ignore_ascii_case("xt"))
        .find_map(|(_, v)| normalize_info_hash(&decode(v)))
}

/// The `tr=` trackers of a `magnet:` URL, decoded.
pub fn trackers_of_magnet(url: &str) -> Vec<String> {
    let Some(query) = url.split_once('?').map(|(_, q)| q) else {
        return vec![];
    };
    query
        .split('&')
        .filter_map(|kv| kv.split_once('='))
        .filter(|(k, _)| k.eq_ignore_ascii_case("tr"))
        .map(|(_, v)| decode(v))
        .collect()
}

/// Trackers from Stremio `sources` (`tracker:<url>` or a bare `udp://`/`http(s)://` URL; `dht:` entries are
/// skipped, DHT is always on), then the public ones; duplicates dropped, at most [`MAX_TRACKERS`].
pub fn trackers(sources: &[String]) -> Vec<String> {
    let mut out: Vec<String> = vec![];
    let from_sources = sources.iter().filter_map(|s| {
        let s = s.trim();
        let url = s.strip_prefix("tracker:").unwrap_or(s);
        let lower = url.to_ascii_lowercase();
        (lower.starts_with("udp://") || lower.starts_with("http://") || lower.starts_with("https://"))
            .then(|| url.to_string())
    });
    for t in from_sources.chain(PUBLIC_TRACKERS.iter().map(|t| t.to_string())) {
        if out.len() >= MAX_TRACKERS {
            break;
        }
        if !out.iter().any(|x| x.eq_ignore_ascii_case(&t)) {
            out.push(t);
        }
    }
    out
}

fn encode(s: &str) -> String {
    let mut out = String::with_capacity(s.len() * 3);
    for b in s.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => out.push(b as char),
            _ => out.push_str(&format!("%{b:02X}")),
        }
    }
    out
}

fn decode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        match bytes[i] {
            b'%' if i + 2 < bytes.len() => {
                match u8::from_str_radix(std::str::from_utf8(&bytes[i + 1..i + 3]).unwrap_or("zz"), 16) {
                    Ok(v) => {
                        out.push(v);
                        i += 3;
                        continue;
                    }
                    Err(_) => out.push(b'%'),
                }
            }
            b'+' => out.push(b' '),
            c => out.push(c),
        }
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn base32(s: &str) -> Option<Vec<u8>> {
    let mut bits: u64 = 0;
    let mut n = 0u32;
    let mut out = Vec::with_capacity(20);
    for c in s.chars() {
        let v = match c.to_ascii_uppercase() {
            c @ 'A'..='Z' => c as u64 - 'A' as u64,
            c @ '2'..='7' => c as u64 - '2' as u64 + 26,
            _ => return None,
        };
        bits = (bits << 5) | v;
        n += 5;
        if n >= 8 {
            n -= 8;
            out.push((bits >> n) as u8);
            bits &= (1 << n) - 1;
        }
    }
    (out.len() == 20).then_some(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    const HASH: &str = "08ada5a7a6183aae1e09d831df6748d566095a10";

    #[test]
    fn magnets_carry_the_hash_the_addon_trackers_then_public_ones() {
        let sources = vec![
            "tracker:udp://tracker.example.org:1337/announce".to_string(),
            "dht:08ada5a7a6183aae1e09d831df6748d566095a10".to_string(),
            "http://t.example.net/announce".to_string(),
            "tracker:udp://tracker.opentrackr.org:1337/announce".to_string(),
            "garbage".to_string(),
        ];
        let mut spec = TorrentSpec::new(&HASH.to_uppercase(), Some(3), &sources).unwrap();
        spec.name = Some("Sintel (2010)".into());
        assert_eq!(spec.info_hash, HASH);
        assert_eq!(spec.file_idx, Some(3));
        assert_eq!(spec.trackers[0], "udp://tracker.example.org:1337/announce");
        assert_eq!(spec.trackers[1], "http://t.example.net/announce");
        assert_eq!(spec.trackers[2], "udp://tracker.opentrackr.org:1337/announce");
        // The public list follows without repeating opentrackr.
        assert_eq!(
            spec.trackers
                .iter()
                .filter(|t| t.contains("opentrackr.org:1337"))
                .count(),
            1
        );
        assert!(spec.trackers.len() <= MAX_TRACKERS);
        let m = spec.magnet();
        assert!(m.starts_with(&format!(
            "magnet:?xt=urn:btih:{HASH}&dn=Sintel%20%282010%29&tr=udp%3A%2F%2Ftracker.example.org%3A1337%2Fannounce"
        )));
        assert_eq!(info_hash_of_magnet(&m).as_deref(), Some(HASH));
        assert_eq!(trackers_of_magnet(&m), spec.trackers);
    }

    #[test]
    fn no_sources_means_the_public_trackers() {
        let spec = TorrentSpec::new(HASH, None, &[]).unwrap();
        assert_eq!(spec.trackers.len(), PUBLIC_TRACKERS.len());
        assert_eq!(spec.file_idx, None);
        assert!(!spec.magnet().contains("&dn="));
    }

    #[test]
    fn info_hashes_are_validated_and_base32_is_converted() {
        assert_eq!(normalize_info_hash("xyz"), None);
        assert_eq!(normalize_info_hash(&"g".repeat(40)), None);
        assert_eq!(normalize_info_hash(&format!("urn:btih:{HASH}")).as_deref(), Some(HASH));
        // base32 of 08ada5a7…5a10
        assert_eq!(
            normalize_info_hash("BCW2LJ5GDA5K4HQJ3AY56Z2I2VTASWQQ").as_deref(),
            Some(HASH)
        );
        assert_eq!(TorrentSpec::new("nope", None, &[]), None);
        assert_eq!(TorrentSpec::new(HASH, Some(-1), &[]).unwrap().file_idx, None);
    }

    #[test]
    fn magnet_urls_from_addons_are_read() {
        let url = format!(
            "magnet:?xt=urn:btih:{}&dn=x&tr=udp%3A%2F%2Fa.example%3A1%2Fannounce",
            HASH.to_uppercase()
        );
        assert_eq!(info_hash_of_magnet(&url).as_deref(), Some(HASH));
        assert_eq!(trackers_of_magnet(&url), vec!["udp://a.example:1/announce".to_string()]);
        assert_eq!(info_hash_of_magnet("https://example.com"), None);
    }
}
