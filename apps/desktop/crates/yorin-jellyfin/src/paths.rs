//! Request paths, relative to the server's base URL (`expected.json › paths`).

pub const SYSTEM_INFO: &str = "/System/Info/Public";
pub const AUTHENTICATE: &str = "/Users/AuthenticateByName";
pub const LOGOUT: &str = "/Sessions/Logout";
pub const PLAYING: &str = "/Sessions/Playing";
pub const PROGRESS: &str = "/Sessions/Playing/Progress";
pub const STOPPED: &str = "/Sessions/Playing/Stopped";

pub const PAGE_SIZE: u32 = 60;
const TYPES: &str = "IncludeItemTypes=Movie,Series,Video";

/// Percent-encodes a query value (unreserved characters stay; a space is `%20`).
pub fn encode(value: &str) -> String {
    let mut out = String::with_capacity(value.len());
    for b in value.bytes() {
        if b.is_ascii_alphanumeric() || b"-_.~".contains(&b) {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

pub fn views(user: &str) -> String {
    format!("/Users/{user}/Views")
}

/// One page of a library's movies and shows by name.
pub fn library(user: &str, parent: &str, start: u32) -> String {
    format!(
        "/Users/{user}/Items?ParentId={parent}&{TYPES}&Recursive=true&SortBy=SortName&SortOrder=Ascending\
         &Fields=ProductionYear&StartIndex={start}&Limit={PAGE_SIZE}"
    )
}

/// A library's newest additions.
pub fn latest(user: &str, parent: &str) -> String {
    format!(
        "/Users/{user}/Items?ParentId={parent}&{TYPES}&Recursive=true&SortBy=DateCreated&SortOrder=Descending\
         &Fields=ProductionYear&StartIndex=0&Limit=20"
    )
}

pub fn resume(user: &str) -> String {
    format!("/Users/{user}/Items/Resume?MediaTypes=Video&Fields=ProductionYear&Limit=20")
}

/// How many movies and shows the user can see (the Library's server card).
pub fn counts(user: &str) -> String {
    format!("/Items/Counts?UserId={user}")
}

pub fn next_up(user: &str) -> String {
    format!("/Shows/NextUp?UserId={user}&Fields=ProductionYear&Limit=20")
}

pub fn search(user: &str, query: &str) -> String {
    format!(
        "/Users/{user}/Items?SearchTerm={}&{TYPES}&Recursive=true&Fields=ProductionYear&Limit=40",
        encode(query.trim())
    )
}

pub fn item(user: &str, id: &str) -> String {
    format!("/Users/{user}/Items/{id}")
}

pub fn episodes(user: &str, series: &str) -> String {
    format!("/Shows/{series}/Episodes?UserId={user}&Fields=Overview,PremiereDate")
}

pub fn playback_info(user: &str, id: &str) -> String {
    format!("/Items/{id}/PlaybackInfo?UserId={user}")
}

pub fn played(user: &str, id: &str) -> String {
    format!("/Users/{user}/PlayedItems/{id}")
}

pub fn poster(base: &str, id: &str, tag: &str) -> String {
    format!(
        "{base}/Items/{id}/Images/Primary?tag={}&maxHeight=600&quality=90",
        encode(tag)
    )
}

pub fn backdrop(base: &str, id: &str, tag: &str) -> String {
    format!(
        "{base}/Items/{id}/Images/Backdrop/0?tag={}&maxWidth=1280&quality=85",
        encode(tag)
    )
}

pub fn still(base: &str, id: &str, tag: &str) -> String {
    format!(
        "{base}/Items/{id}/Images/Primary?tag={}&maxWidth=640&quality=85",
        encode(tag)
    )
}

/// The original file, as is (direct play).
pub fn stream(base: &str, item: &str, media_source: &str, container: &str) -> String {
    format!("{base}/Videos/{item}/stream.{container}?static=true&mediaSourceId={media_source}")
}

/// An external text subtitle track, converted to WebVTT by the server.
pub fn subtitle(base: &str, item: &str, media_source: &str, index: i64) -> String {
    format!("{base}/Videos/{item}/{media_source}/Subtitles/{index}/Stream.vtt")
}
