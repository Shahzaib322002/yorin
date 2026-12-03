//! "Only when a VPN is connected": a best-effort check that internet traffic leaves through a VPN.
//!
//! The rules (pure, over an injectable interface list, so they are unit tested on every OS):
//!
//! 1. **Egress** (every OS): the address the OS would use to reach a public IPv4 host (a UDP socket "connected" to
//!    `1.1.1.1:53`; nothing is sent) belongs to a VPN-like interface. This catches full-tunnel VPNs that install
//!    `0.0.0.0/1` + `128.0.0.0/1` routes as well as a replaced default route.
//! 2. **macOS**: a `utun`/`ipsec`/`ppp` interface that is up with a non-link-local IPv4 address. The system's own
//!    `utun0…` interfaces (iCloud Private Relay, Back to My Mac, Handoff) carry IPv6 link-local addresses only.
//! 3. **Windows**: an adapter whose name, description or type says WireGuard, OpenVPN, TAP, Wintun or a known VPN
//!    client, up with a non-link-local IPv4 address.
//! 4. **Linux**: only rule 1 (`tun*`, `tap*`, `wg*`, `ppp*` and VPN clients' own interface names in the route).
//!
//! What it can't know: whether a split-tunnel VPN (rules 2 and 3) routes BitTorrent, or whether a proxy-style
//! "VPN" (SOCKS, browser extensions) is in use. The UI says "best effort" and names the interface it saw.

use std::net::{IpAddr, Ipv4Addr, UdpSocket};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Os {
    MacOs,
    Windows,
    Linux,
    Other,
}

impl Os {
    pub fn current() -> Self {
        if cfg!(target_os = "macos") {
            Os::MacOs
        } else if cfg!(target_os = "windows") {
            Os::Windows
        } else if cfg!(target_os = "linux") {
            Os::Linux
        } else {
            Os::Other
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum IfaceKind {
    Tunnel,
    Ppp,
    Other,
}

/// One network interface, as the check needs it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Iface {
    /// `utun4`, `wg0`, or on Windows the adapter's friendly name ("Ethernet 3").
    pub name: String,
    /// Windows: the adapter description ("TAP-Windows Adapter V9", "WireGuard Tunnel").
    pub description: Option<String>,
    pub kind: IfaceKind,
    pub up: bool,
    pub ipv4: Vec<Ipv4Addr>,
    pub ipv6: Vec<std::net::Ipv6Addr>,
}

impl Iface {
    pub fn new(name: &str, ipv4: &[Ipv4Addr]) -> Self {
        Self {
            name: name.into(),
            description: None,
            kind: IfaceKind::Other,
            up: true,
            ipv4: ipv4.to_vec(),
            ipv6: vec![],
        }
    }

    fn has_routable_ipv4(&self) -> bool {
        self.ipv4
            .iter()
            .any(|a| !a.is_link_local() && !a.is_loopback() && !a.is_unspecified())
    }

    fn owns(&self, ip: IpAddr) -> bool {
        match ip {
            IpAddr::V4(v4) => self.ipv4.contains(&v4),
            IpAddr::V6(v6) => self.ipv6.contains(&v6),
        }
    }
}

/// The answer, with the interface that made it so for the settings line ("VPN: utun4").
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VpnCheck {
    pub active: bool,
    pub interface: Option<String>,
}

const WINDOWS_HINTS: &[&str] = &[
    "wireguard",
    "openvpn",
    "tap-windows",
    "tap-nordvpn",
    "tap-protonvpn",
    "wintun",
    "nordlynx",
    "mullvad",
    "protonvpn",
    "expressvpn",
    "surfshark",
    "private internet access",
    "cyberghost",
    "windscribe",
    "vpn",
];

fn starts_with_any(name: &str, prefixes: &[&str]) -> bool {
    let lower = name.to_ascii_lowercase();
    prefixes.iter().any(|p| lower.starts_with(p))
}

/// Whether an interface looks like a VPN's, by the OS's naming.
pub fn is_vpn_like(os: Os, iface: &Iface) -> bool {
    match os {
        Os::MacOs => starts_with_any(&iface.name, &["utun", "ipsec", "ppp", "tun", "tap", "wg"]),
        Os::Linux | Os::Other => starts_with_any(
            &iface.name,
            &[
                "tun",
                "tap",
                "wg",
                "ppp",
                "nordlynx",
                "proton",
                "mullvad",
                "tailscale",
                "vpn",
            ],
        ),
        Os::Windows => {
            let text = format!("{} {}", iface.name, iface.description.as_deref().unwrap_or("")).to_ascii_lowercase();
            iface.kind != IfaceKind::Other || WINDOWS_HINTS.iter().any(|h| text.contains(h))
        }
    }
}

/// The rules above over a given interface list and egress address.
pub fn detect(os: Os, ifaces: &[Iface], egress: Option<IpAddr>) -> VpnCheck {
    let found = |iface: &Iface| VpnCheck {
        active: true,
        interface: Some(iface.name.clone()),
    };
    if let Some(ip) = egress {
        if let Some(i) = ifaces.iter().find(|i| i.up && i.owns(ip)) {
            if is_vpn_like(os, i) {
                return found(i);
            }
        }
    }
    let fallback = match os {
        Os::MacOs => ifaces
            .iter()
            .find(|i| i.up && starts_with_any(&i.name, &["utun", "ipsec", "ppp"]) && i.has_routable_ipv4()),
        Os::Windows => ifaces
            .iter()
            .find(|i| i.up && is_vpn_like(os, i) && i.has_routable_ipv4()),
        Os::Linux | Os::Other => None,
    };
    match fallback {
        Some(i) => found(i),
        None => VpnCheck {
            active: false,
            interface: None,
        },
    }
}

/// The local address used for public IPv4 traffic (no packet is sent).
pub fn egress_address() -> Option<IpAddr> {
    let socket = UdpSocket::bind((Ipv4Addr::UNSPECIFIED, 0)).ok()?;
    socket.connect((Ipv4Addr::new(1, 1, 1, 1), 53)).ok()?;
    socket
        .local_addr()
        .ok()
        .map(|a| a.ip())
        .filter(|ip| !ip.is_unspecified())
}

/// This machine's interfaces.
pub fn interfaces() -> Vec<Iface> {
    netdev::get_interfaces()
        .into_iter()
        .map(|i| {
            use netdev::interface::types::InterfaceType;
            let kind = match i.if_type {
                InterfaceType::Tunnel => IfaceKind::Tunnel,
                InterfaceType::Ppp => IfaceKind::Ppp,
                _ => IfaceKind::Other,
            };
            let up = i.is_up();
            Iface {
                name: i.friendly_name.clone().unwrap_or_else(|| i.name.clone()),
                description: i.description.clone(),
                kind: if cfg!(target_os = "windows") {
                    kind
                } else {
                    IfaceKind::Other
                },
                up,
                ipv4: i.ipv4_addrs(),
                ipv6: i.ipv6_addrs(),
            }
        })
        .collect()
}

/// The check on this machine now.
pub fn check() -> VpnCheck {
    detect(Os::current(), &interfaces(), egress_address())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn v4(s: &str) -> Ipv4Addr {
        s.parse().unwrap()
    }

    fn mac_base() -> Vec<Iface> {
        let mut utun0 = Iface::new("utun0", &[]);
        utun0.ipv6 = vec!["fe80::1".parse().unwrap()];
        vec![
            Iface::new("lo0", &[v4("127.0.0.1")]),
            Iface::new("en0", &[v4("192.168.1.20")]),
            utun0,
        ]
    }

    #[test]
    fn macos_without_vpn_is_off_even_with_system_utuns() {
        let check = detect(Os::MacOs, &mac_base(), Some(IpAddr::V4(v4("192.168.1.20"))));
        assert!(!check.active);
        assert_eq!(check.interface, None);
    }

    #[test]
    fn macos_full_tunnel_by_egress_and_by_a_utun_with_ipv4() {
        let mut ifaces = mac_base();
        ifaces.push(Iface::new("utun5", &[v4("10.64.0.2")]));
        let by_egress = detect(Os::MacOs, &ifaces, Some(IpAddr::V4(v4("10.64.0.2"))));
        assert_eq!(by_egress.interface.as_deref(), Some("utun5"));
        // Egress unknown (offline probe): the utun with an IPv4 address still counts.
        assert!(detect(Os::MacOs, &ifaces, None).active);
        // A down utun or a link-local-only one doesn't.
        ifaces.last_mut().unwrap().up = false;
        assert!(!detect(Os::MacOs, &ifaces, None).active);
        ifaces.last_mut().unwrap().up = true;
        ifaces.last_mut().unwrap().ipv4 = vec![v4("169.254.3.3")];
        assert!(!detect(Os::MacOs, &ifaces, None).active);
    }

    #[test]
    fn linux_needs_the_vpn_in_the_route() {
        let ifaces = vec![
            Iface::new("lo", &[v4("127.0.0.1")]),
            Iface::new("eth0", &[v4("192.168.0.5")]),
            Iface::new("wg0", &[v4("10.2.0.2")]),
        ];
        assert!(detect(Os::Linux, &ifaces, Some(IpAddr::V4(v4("10.2.0.2")))).active);
        // A tunnel that isn't routing public traffic (split tunnel) doesn't count on Linux.
        assert!(!detect(Os::Linux, &ifaces, Some(IpAddr::V4(v4("192.168.0.5")))).active);
        assert!(!detect(Os::Linux, &ifaces, None).active);
        let tun = vec![Iface::new("tun0", &[v4("10.8.0.6")])];
        assert!(detect(Os::Linux, &tun, Some(IpAddr::V4(v4("10.8.0.6")))).active);
    }

    #[test]
    fn windows_adapters_by_description_or_type() {
        let mut tap = Iface::new("Ethernet 3", &[v4("10.8.0.2")]);
        tap.description = Some("TAP-Windows Adapter V9".into());
        let wifi = Iface::new("Wi-Fi", &[v4("192.168.1.9")]);
        let mut wg = Iface::new("Proton", &[v4("10.2.0.2")]);
        wg.kind = IfaceKind::Tunnel;
        let mut teredo = Iface::new("Teredo Tunneling Pseudo-Interface", &[]);
        teredo.kind = IfaceKind::Tunnel;
        assert!(!detect(Os::Windows, &[wifi.clone(), teredo.clone()], None).active);
        assert_eq!(
            detect(Os::Windows, &[wifi.clone(), tap], None).interface.as_deref(),
            Some("Ethernet 3")
        );
        assert!(detect(Os::Windows, &[wifi.clone(), wg], Some(IpAddr::V4(v4("10.2.0.2")))).active);
        let mut wireguard = Iface::new("Ethernet 4", &[v4("10.66.0.2")]);
        wireguard.description = Some("WireGuard Tunnel".into());
        assert!(detect(Os::Windows, &[wifi, wireguard], None).active);
    }

    #[test]
    fn the_probe_runs() {
        // Smoke test only: the real answer depends on the machine.
        let _ = check();
    }
}
