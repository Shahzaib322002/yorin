//! `PROPFIND` (`Depth: 1`) and its `multistatus` answer, read namespace-agnostically (servers write `D:`, `d:`,
//! `lp1:` or a default namespace) and only from the `200` propstat.

use quick_xml::{events::Event, Reader};

use crate::{
    listing::{self, Entry, RawEntry},
    share::decode_percent,
};

/// The request body: only what a listing needs.
pub const BODY: &str = "<?xml version=\"1.0\" encoding=\"utf-8\"?><D:propfind xmlns:D=\"DAV:\"><D:prop><D:resourcetype/><D:getcontentlength/><D:getlastmodified/></D:prop></D:propfind>";
pub const CONTENT_TYPE: &str = "application/xml; charset=utf-8";

/// One `<response>`: its href as sent, whether it is a collection, its size.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Response {
    pub href: String,
    pub folder: bool,
    pub size: Option<u64>,
}

#[derive(Default)]
struct PropStat {
    folder: bool,
    size: String,
    status: String,
}

/// The responses of a `multistatus` document. `Err` when it isn't one.
pub fn parse(xml: &str) -> Result<Vec<Response>, String> {
    let mut reader = Reader::from_str(xml);
    let mut stack: Vec<String> = vec![];
    let mut out = vec![];
    let mut seen_multistatus = false;
    let mut current: Option<Response> = None;
    let mut prop: Option<PropStat> = None;
    let mut text = String::new();
    loop {
        let event = reader.read_event().map_err(|e| e.to_string())?;
        match event {
            Event::Start(e) => {
                let name = e.local_name().as_ref().to_lowercase();
                match name.as_str() {
                    "multistatus" => seen_multistatus = true,
                    "response" => current = Some(Response::default()),
                    "propstat" => prop = Some(PropStat::default()),
                    "collection" if stack.iter().any(|s| s == "resourcetype") => {
                        if let Some(p) = prop.as_mut() {
                            p.folder = true;
                        }
                    }
                    _ => {}
                }
                text.clear();
                stack.push(name);
            }
            Event::Empty(e) => {
                let name = e.local_name().as_ref().to_lowercase();
                if name == "collection" && stack.iter().any(|s| s == "resourcetype") {
                    if let Some(p) = prop.as_mut() {
                        p.folder = true;
                    }
                }
            }
            Event::Text(t) => text.push_str(&t.xml10_content()),
            Event::CData(t) => text.push_str(&t.xml10_content()),
            Event::GeneralRef(r) => {
                if let Ok(Some(c)) = r.resolve_char_ref() {
                    text.push(c);
                } else if let Some(s) = quick_xml::escape::resolve_predefined_entity(&r.xml10_content()) {
                    text.push_str(s);
                }
            }
            Event::End(_) => {
                let name = stack.pop().unwrap_or_default();
                match name.as_str() {
                    "href" if prop.is_none() => {
                        if let Some(r) = current.as_mut() {
                            r.href = text.trim().to_string();
                        }
                    }
                    "getcontentlength" => {
                        if let Some(p) = prop.as_mut() {
                            p.size = text.trim().to_string();
                        }
                    }
                    "status" => {
                        if let Some(p) = prop.as_mut() {
                            p.status = text.trim().to_string();
                        }
                    }
                    "propstat" => {
                        if let (Some(p), Some(r)) = (prop.take(), current.as_mut()) {
                            let code = p.status.split_whitespace().nth(1).unwrap_or("200");
                            if code == "200" {
                                r.folder |= p.folder;
                                if let Ok(n) = p.size.parse() {
                                    r.size = Some(n);
                                }
                            }
                        }
                    }
                    "response" => {
                        if let Some(r) = current.take().filter(|r| !r.href.is_empty()) {
                            out.push(r);
                        }
                    }
                    _ => {}
                }
                text.clear();
            }
            Event::Eof => break,
            _ => {}
        }
    }
    if !seen_multistatus {
        return Err("not a WebDAV answer".into());
    }
    Ok(out)
}

/// The decoded path of an href (absolute URL or absolute path), without a trailing slash.
pub fn href_path(href: &str) -> String {
    let path = match href.find("://") {
        Some(i) => match href[i + 3..].find('/') {
            Some(j) => &href[i + 3 + j..],
            None => "",
        },
        None => href,
    };
    let path = path.split(['?', '#']).next().unwrap_or("");
    decode_percent(path).trim_end_matches('/').to_string()
}

/// A folder's entries from its `PROPFIND` answer: the folder itself is the response at the requested path (or, when
/// a proxy rewrote the prefix, the first response if it is a collection); entries are its direct children only.
pub fn entries(xml: &str, base: &str, folder: &str) -> Result<Vec<Entry>, String> {
    let responses = parse(xml)?;
    let wanted = format!("{}{}", href_path(base), folder.trim_end_matches('/'));
    let paths: Vec<String> = responses.iter().map(|r| href_path(&r.href)).collect();
    let me = paths
        .iter()
        .position(|p| p.to_lowercase() == wanted.to_lowercase())
        .or_else(|| responses.first().filter(|r| r.folder).map(|_| 0));
    let own = me.map(|i| paths[i].clone()).unwrap_or(wanted).to_lowercase();
    let raw = responses
        .iter()
        .zip(&paths)
        .enumerate()
        .filter(|(i, _)| Some(*i) != me)
        .filter_map(|(_, (r, p))| {
            let (parent, name) = p.rsplit_once('/')?;
            (parent.to_lowercase() == own && !name.is_empty()).then(|| RawEntry {
                name: name.to_string(),
                folder: r.folder,
                size: r.size,
            })
        })
        .collect();
    Ok(listing::build(folder, raw))
}
