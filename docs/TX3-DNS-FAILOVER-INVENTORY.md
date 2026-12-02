# CR8806 — measured DNS baseline
Date: 2026-12-02. Source: owner SSH output. HOLD MERGE / NO RELEASE.
- armv7l kernel 4.4.60; MemTotal 183084 KiB; used excluding buffers/cache 109332 KiB; free excluding buffers/cache 73752 KiB; no swap. Overlay available 16.6 MiB; tmpfs available 80.3 MiB.
- WAN eth0 192.168.1.3/24 via 192.168.1.1; br-lan 192.168.31.1/24; br-miot 192.168.32.1/24 down. TX3 192.168.31.11.
- dnsmasq 2.80 with IPv6, DHCP, no-DHCPv6, loop-detect, no-inotify. Process uses -C /var/etc/dnsmasq.conf.cfg01411c.
- UCI dhcp.@dnsmasq[0]: resolvfile=/tmp/resolv.conf.auto, allservers=1; noresolv, strictorder, port unset. Generated config includes all-servers, server=/lan/, resolv-file=/tmp/resolv.conf.auto.
- /etc/resolv.conf -> /tmp/resolv.conf. Both /tmp/resolv.conf and /tmp/resolv.conf.auto exist. Never overwrite either WAN/system-owned file.
- timeout, nslookup, ubus, uci, procd, flock, logger present.
- dhcp.lan.ra=server and dhcp.lan.dhcpv6=server; dns_service unset. Actual IPv6 advertisements must be checked in UAT.
## Design
Keep NAT, DHCP, local names, existing monitoring and Custom Panel. Dedicated /tmp/tx3-dns/resolv.conf, atomically update on transitions; verify actual dnsmasq polling, timestamps and absence of no-poll before activation. Initial fallback AdGuard 94.140.14.14/94.140.15.15; primary only TX3; emergency original WAN upstream when public DNS fails (filter/privacy tradeoff). Preserve all-servers with mutually exclusive upstream sets. 5s probe interval, 1s timeout target, 2 failures/3 successes, target <=12s failover subject to measurement. Real DNS query validation, independent watchdog and procd respawn; fallback on startup, watcher crash or stale heartbeat. No flash writes per poll. Explicit rollback original UCI option state, preserve unrelated changes. Verify IPv6 DNS, boot order, kill/hang, WAN outage, reboot and rollback during UAT. No automatic changes to live router.
