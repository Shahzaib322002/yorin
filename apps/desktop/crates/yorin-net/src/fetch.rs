//! Browser-like request metadata for `Fetch` kinds (the iOS `Fetch`): Accept, Sec-Fetch-*, Priority, Origin.
//! Headers the request already has always win.

use url::Url;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FetchKind {
    Document,
    Xhr,
    Image,
}

impl FetchKind {
    pub fn parse(s: &str) -> Option<Self> {
        match s {
            "document" => Some(Self::Document),
            "xhr" => Some(Self::Xhr),
            "image" => Some(Self::Image),
            _ => None,
        }
    }

    fn accept(self) -> &'static str {
        match self {
            Self::Document => "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            Self::Image => {
                "image/webp,image/avif,image/jxl,image/heic,image/heic-sequence,video/*;q=0.8,image/png,image/svg+xml,image/*;q=0.8,*/*;q=0.5"
            }
            Self::Xhr => "*/*",
        }
    }

    fn mode(self) -> &'static str {
        match self {
            Self::Document => "navigate",
            Self::Xhr => "cors",
            Self::Image => "no-cors",
        }
    }

    fn destination(self) -> &'static str {
        match self {
            Self::Document => "document",
            Self::Xhr => "empty",
            Self::Image => "image",
        }
    }

    fn priority(self) -> &'static str {
        match self {
            Self::Document => "u=0, i",
            Self::Xhr => "u=3, i",
            Self::Image => "u=5, i",
        }
    }
}

pub fn origin(url: &Url) -> String {
    url.origin().ascii_serialization()
}

fn registrable(host: Option<&str>) -> Option<String> {
    let host = host?;
    let labels: Vec<&str> = host.split('.').collect();
    if labels.len() < 2 {
        return Some(host.to_string());
    }
    Some(labels[labels.len() - 2..].join("."))
}

fn relation(initiator: &Url, target: &Url) -> &'static str {
    if origin(initiator) == origin(target) {
        "same-origin"
    } else if registrable(initiator.host_str()).is_some()
        && registrable(initiator.host_str()) == registrable(target.host_str())
    {
        "same-site"
    } else {
        "cross-site"
    }
}

/// Adds the headers a browser would send for this kind of request.
pub fn apply(
    kind: FetchKind,
    headers: &mut Vec<(String, String)>,
    url: &Url,
    method: &str,
    initiator: Option<&Url>,
    site: Option<&Url>,
    accept_language: &str,
) {
    let has = |headers: &Vec<(String, String)>, name: &str| headers.iter().any(|(k, _)| k.eq_ignore_ascii_case(name));
    let referer = headers
        .iter()
        .find(|(k, _)| k.eq_ignore_ascii_case("referer"))
        .and_then(|(_, v)| Url::parse(v).ok());
    let initiator = initiator.cloned().or(referer).or_else(|| site.cloned());
    let mut fill = |name: &str, value: &str| {
        if !value.is_empty() && !has(headers, name) {
            headers.push((name.to_string(), value.to_string()));
        }
    };
    fill("Accept-Language", accept_language);
    fill("Accept", kind.accept());
    if url.scheme() == "https" {
        fill(
            "Sec-Fetch-Site",
            initiator.as_ref().map(|i| relation(i, url)).unwrap_or("none"),
        );
        fill("Sec-Fetch-Mode", kind.mode());
        fill("Sec-Fetch-Dest", kind.destination());
    }
    fill("Priority", kind.priority());
    if let Some(initiator) = initiator {
        if !has(headers, "origin") {
            let cross_xhr = kind == FetchKind::Xhr && origin(&initiator) != origin(url);
            if (method != "GET" && method != "HEAD") || cross_xhr {
                headers.push(("Origin".into(), origin(&initiator)));
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn xhr_cross_origin_gets_origin() {
        let mut h = vec![];
        let url = Url::parse("https://api.example.com/x").unwrap();
        let site = Url::parse("https://www.example.com/").unwrap();
        apply(FetchKind::Xhr, &mut h, &url, "GET", None, Some(&site), "en-US,en;q=0.9");
        let get = |n: &str| h.iter().find(|(k, _)| k == n).map(|(_, v)| v.as_str());
        assert_eq!(get("Sec-Fetch-Site"), Some("same-site"));
        assert_eq!(get("Origin"), Some("https://www.example.com"));
        assert_eq!(get("Accept"), Some("*/*"));
    }

    #[test]
    fn existing_headers_win() {
        let mut h = vec![("accept".to_string(), "x".to_string())];
        let url = Url::parse("https://a.com/").unwrap();
        apply(FetchKind::Document, &mut h, &url, "GET", None, None, "");
        assert_eq!(h.iter().filter(|(k, _)| k.eq_ignore_ascii_case("accept")).count(), 1);
        assert!(h.iter().any(|(k, v)| k == "Sec-Fetch-Site" && v == "none"));
    }
}
