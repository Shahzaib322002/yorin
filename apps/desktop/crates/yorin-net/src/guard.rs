//! The source network guard (the iOS `MediaNetworkGuard` rules): sources may only reach the public internet.
//!
//! Three layers: the URL check (scheme, blocked names, literal addresses), a resolver that drops non-public
//! addresses after DNS, and the same URL check on every redirect hop (redirects are followed by hand in
//! `client.rs`). User-configured targets such as a LAN Komga server (later) use a separate, unguarded client.

use std::net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr};

use reqwest::dns::{Addrs, Name, Resolve, Resolving};
use url::Url;

use crate::NetError;

/// Host names a source may never reach, before any DNS lookup.
pub fn is_blocked_host(host: &str) -> bool {
    let h = host.trim_end_matches('.').to_ascii_lowercase();
    h == "localhost"
        || [".local", ".lan", ".internal", ".localhost", ".home.arpa"]
            .iter()
            .any(|suffix| h.ends_with(suffix))
}

/// True for addresses on the public internet: not private, loopback, link-local, CGNAT, multicast,
/// documentation, benchmarking, unspecified or reserved ranges (and the IPv6 equivalents, incl. mapped v4).
pub fn is_public_ip(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(v4) => is_public_v4(v4),
        IpAddr::V6(v6) => {
            if let Some(v4) = v6.to_ipv4_mapped() {
                return is_public_v4(v4);
            }
            let seg = v6.segments();
            !(v6.is_unspecified()
                || v6.is_loopback()
                || v6.is_multicast()
                || (seg[0] & 0xfe00) == 0xfc00 // unique local fc00::/7
                || (seg[0] & 0xffc0) == 0xfe80 // link-local fe80::/10
                || (seg[0] == 0x2001 && seg[1] == 0x0db8) // documentation
                || (seg[0] == 0x0064 && seg[1] == 0xff9b) // NAT64 (could reach private v4)
                || v6 == Ipv6Addr::new(0, 0, 0, 0, 0, 0xffff, 0, 0))
        }
    }
}

fn is_public_v4(ip: Ipv4Addr) -> bool {
    let [a, b, c, _] = ip.octets();
    !(ip.is_private()
        || ip.is_loopback()
        || ip.is_link_local()
        || ip.is_multicast()
        || ip.is_broadcast()
        || ip.is_unspecified()
        || ip.is_documentation()
        || a == 0
        || (a == 100 && (64..=127).contains(&b)) // CGNAT 100.64/10
        || (a == 192 && b == 0 && c == 0) // IETF protocol assignments
        || (a == 198 && (b == 18 || b == 19)) // benchmarking
        || a >= 240) // reserved
}

/// The URL check: http(s) only, no blocked names, no non-public literal addresses.
pub fn check_url(url: &Url) -> Result<(), NetError> {
    match url.scheme() {
        "http" | "https" => {}
        other => return Err(NetError::Blocked(format!("{other}: URLs are not allowed"))),
    }
    let host = url.host_str().ok_or_else(|| NetError::InvalidUrl(url.to_string()))?;
    if is_blocked_host(host) {
        return Err(NetError::Blocked(host.to_string()));
    }
    let literal = host.trim_start_matches('[').trim_end_matches(']');
    if let Ok(ip) = literal.parse::<IpAddr>() {
        if !is_public_ip(ip) {
            return Err(NetError::Blocked(host.to_string()));
        }
    }
    Ok(())
}

/// A resolver that keeps only public addresses, so a public name that resolves to 127.0.0.1 or a LAN address
/// (DNS rebinding) never connects.
#[derive(Debug, Default, Clone)]
pub struct GuardedResolver;

impl Resolve for GuardedResolver {
    fn resolve(&self, name: Name) -> Resolving {
        Box::pin(async move {
            let host = name.as_str().to_string();
            if is_blocked_host(&host) {
                return Err(Box::new(NetError::Blocked(host)) as Box<dyn std::error::Error + Send + Sync>);
            }
            let addrs: Vec<SocketAddr> = tokio::net::lookup_host((host.as_str(), 0))
                .await?
                .filter(|a| is_public_ip(a.ip()))
                .collect();
            if addrs.is_empty() {
                return Err(Box::new(NetError::Blocked(host)) as Box<dyn std::error::Error + Send + Sync>);
            }
            Ok(Box::new(addrs.into_iter()) as Addrs)
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn guard_blocks_local_names() {
        assert!(is_blocked_host("localhost"));
        assert!(is_blocked_host("nas.local"));
        assert!(is_blocked_host("Router.LAN."));
        assert!(!is_blocked_host("example.org"));
    }

    #[test]
    fn private_addresses_are_not_public() {
        for ip in [
            "127.0.0.1",
            "10.1.2.3",
            "172.16.0.1",
            "192.168.1.1",
            "169.254.1.1",
            "100.64.0.1",
            "0.0.0.0",
            "224.0.0.1",
            "::1",
            "fd00::1",
            "fe80::1",
            "::ffff:192.168.0.1",
        ] {
            assert!(!is_public_ip(ip.parse().unwrap()), "{ip}");
        }
        for ip in ["1.1.1.1", "93.184.216.34", "2606:4700::1111"] {
            assert!(is_public_ip(ip.parse().unwrap()), "{ip}");
        }
    }

    #[test]
    fn url_check() {
        assert!(check_url(&Url::parse("https://example.org/a").unwrap()).is_ok());
        assert!(check_url(&Url::parse("http://127.0.0.1:8080/").unwrap()).is_err());
        assert!(check_url(&Url::parse("http://[::1]/").unwrap()).is_err());
        assert!(check_url(&Url::parse("file:///etc/passwd").unwrap()).is_err());
        assert!(check_url(&Url::parse("https://printer.local/").unwrap()).is_err());
    }
}
