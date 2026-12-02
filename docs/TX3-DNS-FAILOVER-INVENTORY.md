# CR8806 — measured DNS baseline
Date: 2026-12-02. Source: owner SSH output. HOLD MERGE / NO DEPLOY.
- armv7l kernel 4.4.60; MemTotal 183084 KiB; used excluding buffers/cache 109332 KiB; free excluding buffers/cache 73752 KiB; no swap. Overlay available 16.6 MiB; tmpfs available 80.3 MiB.
- WAN eth0 192.168.1.3/24 via 192.168.1.1; br-lan 192.168.31.1/24; br-miot 192.168.32.1/24 down. TX3 192.168.31.11.
- dnsmasq 2.80 with IPv6, DHCP, no-DHCPv6, loop-detect, no-inotify. Process uses -C /var/etc/dnsmasq.conf.cfg01411c.
- UCI dhcp.@dnsmasq[0]: resolvfile=/tmp/resolv.conf.auto, allservers=1; noresolv, strictorder, port unset. Generated config includes all-servers, server=/lan/, resolv-file=/tmp/resolv.conf.auto.
- /etc/resolv.conf -> /tmp/resolv.conf. Both /tmp/resolv.conf and /tmp/resolv.conf.auto exist. Never overwrite either WAN/system-owned file.
- timeout, nslookup, ubus, uci, procd, flock, logger present.
- dhcp.lan.ra=server and dhcp.lan.dhcpv6=server; dns_service unset. Actual IPv6 advertisements must be checked in UAT.
## Design
Keep NAT, DHCP, local names, existing monitoring and Custom Panel unchanged. The accepted candidate owns only `/tmp/tx3-dns/resolv.conf` and its own service files. Primary is TX3 AdGuard Home at 192.168.31.11; fallback is exactly 94.140.14.14 and 94.140.15.15. There is no WAN-derived third state. Runtime resolver updates are atomic and do not write flash or restart dnsmasq. Persistent UCI changes occur only during explicit installation or rollback. See `docs/ADGUARD-DNS-FAILOVER-UAT.md` for measured and unverified gates.
