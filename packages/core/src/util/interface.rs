//! Enumeration and filtering of the local network interfaces.

use std::net::{IpAddr, Ipv4Addr};

/// Returns `true` for the RFC 2544 benchmarking range (`198.18.0.0/15`), which
/// Clash / Mihomo / Sing-box / Shadowrocket use for TUN virtual adapters and
/// Fake-IP pools.
pub(crate) fn is_clash_tun_ipv4(address: Ipv4Addr) -> bool {
    let [a, b, ..] = address.octets();
    a == 198 && (b == 18 || b == 19)
}

/// Returns `true` when an interface name clearly belongs to a proxy/VPN TUN
/// adapter (e.g. Clash Verge Wintun `Meta`/`Clash`/`Mihomo`, Android `tun0`,
/// macOS/iOS `utun*`).
pub(crate) fn is_proxy_tun_interface_name(name: &str) -> bool {
    let lower = name.trim().to_ascii_lowercase();
    if lower == "meta"
        || lower == "mihomo"
        || lower == "clash"
        || lower == "sing-box"
        || lower == "wintun"
        || lower.contains("clash")
        || lower.contains("mihomo")
        || lower.contains("wintun")
    {
        return true;
    }

    if let Some(rest) = lower.strip_prefix("tun") {
        if rest.is_empty() || rest.chars().all(|c| c.is_ascii_digit()) {
            return true;
        }
    }

    if let Some(rest) = lower.strip_prefix("utun") {
        if rest.is_empty() || rest.chars().all(|c| c.is_ascii_digit()) {
            return true;
        }
    }

    false
}

/// Returns `true` when an interface should be skipped automatically because it
/// is a proxy TUN adapter or has only APIPA (`169.254.0.0/16`) addresses.
pub(crate) fn is_proxy_tun_or_apipa_interface(name: &str, addresses: &[IpAddr]) -> bool {
    if is_proxy_tun_interface_name(name) {
        return true;
    }

    if addresses
        .iter()
        .any(|addr| matches!(addr, IpAddr::V4(v4) if is_clash_tun_ipv4(*v4)))
    {
        return true;
    }

    let mut has_v4 = false;
    let mut all_v4_link_local = true;
    let mut has_routable_v6 = false;
    for addr in addresses {
        match addr {
            IpAddr::V4(v4) => {
                has_v4 = true;
                if !v4.is_link_local() {
                    all_v4_link_local = false;
                }
            }
            IpAddr::V6(v6) => {
                if !v6.is_unicast_link_local() {
                    has_routable_v6 = true;
                }
            }
        }
    }

    has_v4 && all_v4_link_local && !has_routable_v6
}

/// Finds the local non-TUN IPv4 address whose subnet contains `peer` (using
/// longest-prefix match), so outgoing LAN connections can bind directly to the
/// physical NIC and bypass Wintun/TUN default routes.
pub(crate) fn local_ipv4_for_peer(peer: Ipv4Addr) -> Option<Ipv4Addr> {
    if peer.is_loopback() || peer.is_link_local() || is_clash_tun_ipv4(peer) {
        return None;
    }

    let interfaces = if_addrs::get_if_addrs().ok()?;
    let peer_bits = u32::from(peer);
    let mut best: Option<(u32, Ipv4Addr)> = None;

    for interface in interfaces {
        if interface.is_loopback() || is_proxy_tun_interface_name(&interface.name) {
            continue;
        }

        let if_addrs::IfAddr::V4(v4) = interface.addr else {
            continue;
        };

        if v4.ip == peer || v4.ip.is_link_local() || is_clash_tun_ipv4(v4.ip) {
            continue;
        }

        let mask_bits = u32::from(v4.netmask);
        // Ignore /0 (catch-all) and /32 (point-to-point host) masks.
        if mask_bits == 0 || mask_bits == u32::MAX {
            continue;
        }

        if (peer_bits & mask_bits) == (u32::from(v4.ip) & mask_bits) {
            let prefix_len = mask_bits.count_ones();
            if best.is_none_or(|(best_prefix, _)| prefix_len > best_prefix) {
                best = Some((prefix_len, v4.ip));
            }
        }
    }

    best.map(|(_, ip)| ip)
}

/// Restricts the network interfaces that are used.
///
/// Filters are matched against every address of an interface. A `*` matches one
/// or more characters that are not a `.`, so `192.168.1.*` matches
/// `192.168.1.42` but not `192.168.10.1`.
#[derive(Clone, Debug, Default)]
pub struct InterfaceFilter {
    /// When set, only interfaces with a matching address are used.
    pub whitelist: Option<Vec<String>>,

    /// When set, interfaces with a matching address are skipped.
    pub blacklist: Option<Vec<String>>,
}

impl InterfaceFilter {
    /// Returns `true` when an interface with the given addresses must not be used.
    pub fn is_ignored(&self, addresses: &[IpAddr]) -> bool {
        if let Some(whitelist) = &self.whitelist {
            if !any_address_matches(addresses, whitelist) {
                return true;
            }
        }

        if let Some(blacklist) = &self.blacklist {
            if any_address_matches(addresses, blacklist) {
                return true;
            }
        }

        false
    }
}

/// Returns `true` when at least one of `addresses` matches at least one of `patterns`.
fn any_address_matches(addresses: &[IpAddr], patterns: &[String]) -> bool {
    addresses.iter().any(|address| {
        let address = address.to_string();
        patterns
            .iter()
            .any(|pattern| matches_ip_filter(pattern, &address))
    })
}

/// Matches the whole address against a filter pattern.
fn matches_ip_filter(pattern: &str, address: &str) -> bool {
    match pattern.split_once('*') {
        None => pattern == address,
        Some((prefix, rest)) => {
            let Some(remainder) = address.strip_prefix(prefix) else {
                return false;
            };

            // `*` must consume at least one character and may not cross a `.`.
            let max_len = remainder
                .find('.')
                .unwrap_or(remainder.len())
                .min(remainder.len());

            (1..=max_len).any(|len| matches_ip_filter(rest, &remainder[len..]))
        }
    }
}

/// A local IPv4 address that a multicast socket can be bound to.
#[derive(Clone, Debug, Eq, PartialEq)]
pub(crate) struct LocalInterfaceV4 {
    /// The name of the interface, only used for logging.
    pub(crate) name: String,

    /// The IPv4 address of the interface, used to join the multicast group.
    pub(crate) address: Ipv4Addr,
}

/// A local interface that an IPv6 multicast socket can be bound to.
///
/// IPv6 group membership is joined per interface rather than per address, so a
/// single socket per interface covers all of its IPv6 addresses.
#[derive(Clone, Debug, Eq, PartialEq)]
pub(crate) struct LocalInterfaceV6 {
    /// The name of the interface, only used for logging.
    pub(crate) name: String,

    /// The index of the interface, used to join the multicast group.
    pub(crate) index: u32,
}

/// The local network interfaces that multicast sockets can be bound to.
pub(crate) struct LocalInterfaces {
    /// One entry per IPv4 address of an interface.
    pub(crate) v4: Vec<LocalInterfaceV4>,

    /// One entry per interface that has at least one IPv6 address.
    pub(crate) v6: Vec<LocalInterfaceV6>,
}

/// Returns the addresses of all non-loopback interfaces that pass `filter`.
pub(crate) fn local_interfaces(filter: &InterfaceFilter) -> std::io::Result<LocalInterfaces> {
    struct Entry {
        name: String,
        index: Option<u32>,
        addresses: Vec<IpAddr>,
    }

    // Filters apply to an interface as a whole, so all of its addresses have to
    // be known before any of them can be accepted.
    let mut by_name: Vec<Entry> = Vec::new();
    for interface in if_addrs::get_if_addrs()? {
        if interface.is_loopback() {
            continue;
        }

        match by_name
            .iter_mut()
            .find(|entry| entry.name == interface.name)
        {
            Some(entry) => {
                entry.index = entry.index.or(interface.index);
                entry.addresses.push(interface.ip());
            }
            None => by_name.push(Entry {
                name: interface.name.clone(),
                index: interface.index,
                addresses: vec![interface.ip()],
            }),
        }
    }

    let mut result = LocalInterfaces {
        v4: Vec::new(),
        v6: Vec::new(),
    };
    for entry in by_name {
        if filter.whitelist.is_none()
            && is_proxy_tun_or_apipa_interface(&entry.name, &entry.addresses)
        {
            tracing::debug!(
                "Skipping virtual TUN/APIPA network interface {} ({:?})",
                entry.name,
                entry.addresses
            );
            continue;
        }

        if filter.is_ignored(&entry.addresses) {
            tracing::debug!(
                "Ignoring network interface {} ({:?})",
                entry.name,
                entry.addresses
            );
            continue;
        }

        let mut has_v6 = false;
        for address in &entry.addresses {
            match address {
                // IPv4 group membership is joined per address.
                IpAddr::V4(address) => {
                    if filter.whitelist.is_none()
                        && (address.is_link_local() || is_clash_tun_ipv4(*address))
                    {
                        continue;
                    }
                    result.v4.push(LocalInterfaceV4 {
                        name: entry.name.clone(),
                        address: *address,
                    });
                }
                IpAddr::V6(_) => has_v6 = true,
            }
        }

        if has_v6 {
            match entry.index {
                Some(index) => result.v6.push(LocalInterfaceV6 {
                    name: entry.name,
                    index,
                }),
                // Joining an IPv6 group requires the interface index.
                None => tracing::debug!(
                    "Interface {} has no index, not using it for IPv6 multicast",
                    entry.name
                ),
            }
        }
    }

    Ok(result)
}

/// The IPv4 addresses of all usable (non-loopback, unfiltered) local
/// interfaces, e.g. the subnets to fall back-scan when multicast is silent.
pub fn local_interface_addresses(filter: &InterfaceFilter) -> std::io::Result<Vec<Ipv4Addr>> {
    Ok(local_interfaces(filter)?
        .v4
        .into_iter()
        .map(|interface| interface.address)
        .collect())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ip(address: &str) -> IpAddr {
        address.parse().unwrap()
    }

    #[test]
    fn test_exact_pattern() {
        assert!(matches_ip_filter("192.168.1.42", "192.168.1.42"));
        assert!(!matches_ip_filter("192.168.1.42", "192.168.1.43"));
    }

    #[test]
    fn test_wildcard_does_not_cross_dots() {
        assert!(matches_ip_filter("192.168.1.*", "192.168.1.42"));
        assert!(!matches_ip_filter("192.168.1.*", "192.168.1.42.1"));
        assert!(!matches_ip_filter("192.168.*", "192.168.1.42"));
        assert!(matches_ip_filter("192.168.*.42", "192.168.1.42"));
    }

    #[test]
    fn test_wildcard_requires_at_least_one_character() {
        assert!(!matches_ip_filter("192.168.1.*", "192.168.1."));
    }

    #[test]
    fn test_multiple_wildcards() {
        assert!(matches_ip_filter("192.*.*.42", "192.168.1.42"));
        assert!(!matches_ip_filter("192.*.*.42", "192.168.1.43"));
    }

    #[test]
    fn test_ipv6_wildcard() {
        assert!(matches_ip_filter("1::1:*:3", "1::1:2:3"));
        assert!(!matches_ip_filter("1::1:*:3", "1::1:2:4"));
    }

    #[test]
    fn test_no_filter_accepts_everything() {
        let filter = InterfaceFilter::default();
        assert!(!filter.is_ignored(&[ip("192.168.1.42")]));
    }

    #[test]
    fn test_whitelist_skips_non_matching_interfaces() {
        let filter = InterfaceFilter {
            whitelist: Some(vec!["192.168.1.*".to_string()]),
            blacklist: None,
        };

        assert!(!filter.is_ignored(&[ip("192.168.1.42")]));
        assert!(filter.is_ignored(&[ip("10.0.0.1")]));
        // A single matching address is enough to keep the interface.
        assert!(!filter.is_ignored(&[ip("10.0.0.1"), ip("192.168.1.42")]));
    }

    #[test]
    fn test_blacklist_skips_matching_interfaces() {
        let filter = InterfaceFilter {
            whitelist: None,
            blacklist: Some(vec!["10.0.0.*".to_string()]),
        };

        assert!(!filter.is_ignored(&[ip("192.168.1.42")]));
        assert!(filter.is_ignored(&[ip("10.0.0.1")]));
        // A single matching address is enough to drop the interface.
        assert!(filter.is_ignored(&[ip("192.168.1.42"), ip("10.0.0.1")]));
    }

    #[test]
    fn test_blacklist_wins_over_whitelist() {
        let filter = InterfaceFilter {
            whitelist: Some(vec!["192.168.*.*".to_string()]),
            blacklist: Some(vec!["192.168.1.*".to_string()]),
        };

        assert!(!filter.is_ignored(&[ip("192.168.2.42")]));
        assert!(filter.is_ignored(&[ip("192.168.1.42")]));
    }

    #[test]
    fn test_clash_tun_and_apipa_detection() {
        assert!(is_clash_tun_ipv4(Ipv4Addr::new(198, 18, 0, 1)));
        assert!(is_clash_tun_ipv4(Ipv4Addr::new(198, 19, 255, 254)));
        assert!(!is_clash_tun_ipv4(Ipv4Addr::new(192, 168, 0, 104)));

        assert!(is_proxy_tun_or_apipa_interface(
            "Meta",
            &[ip("198.18.0.1")]
        ));
        assert!(is_proxy_tun_or_apipa_interface(
            "tun0",
            &[ip("172.19.0.1")]
        ));
        assert!(is_proxy_tun_or_apipa_interface(
            "Clash",
            &[ip("172.19.0.1")]
        ));
        assert!(is_proxy_tun_or_apipa_interface(
            "Ethernet",
            &[ip("169.254.250.19")]
        ));
        assert!(!is_proxy_tun_or_apipa_interface(
            "WiFi",
            &[ip("192.168.0.104")]
        ));
        assert!(!is_proxy_tun_or_apipa_interface(
            "wlan0",
            &[ip("192.168.0.105"), ip("fe80::1")]
        ));
    }
}
