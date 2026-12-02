# AdGuard Home / CR8806 — hardware UAT baseline
2026-12-02, owner-provided SSH evidence. Supersedes Blocky design. HOLD MERGE / NO RELEASE.

TX3: native ARM64 AdGuard Home v1.0.1, /opt/AdGuardHome, DNS 192.168.31.11:53 TCP/UDP, web 192.168.31.11:3003, HaGeZi Normal, configured Cloudflare DoH and 4 MiB DNS cache, observed RAM 54.16 MiB. Blocky service and firewall removed. ASF/Tailscale/monitor/backup remained active. Host systemd-resolved loopback preserved. Dedicated TX3_ADGUARD iptables chain before ts-input permits router 192.168.31.1 on eth0, drops other DNS clients; firewall systemd dependency enabled. Actual rules verified; repeat negative-client and reboot tests for AdGuard.

CR8806: dnsmasq 2.80 START=19; failover procd START=15. Dedicated /tmp/tx3-dns/resolv.conf; original /tmp/resolv.conf.auto contains 94.140.14.14 and 94.140.15.15. Two states primary/fallback, 2 failures/3 successes. No periodic flash writes, no dnsmasq restart during ordinary transition intended. BusyBox 1.25.1 timeout -t SECS (exit 143 on TERM); nc IP PORT; hexdump -v -e '1/1 "%u "' available; od/logread absent. nslookup produced false positives during confirmed DNS service outage (22:24:48–22:25:19); NAT OUTPUT had no redirect rules. Root cause of nslookup behavior unresolved. Replacement direct TCP DNS frame validates length, ID, response flag, RCODE, question and answer count. Fixed-name probe may mask upstream failures via cache.

## Measured transition evidence
- 22:31:41 primary, good=3 bad=0
- 22:31:50 AdGuard stopped, inactive
- 22:31:56 fallback, good=0 bad=2; nameservers 94.140.14.14/94.140.15.15
- 22:32:21 AdGuard start requested
- 22:32:35 primary, good=3 bad=0; nameserver 192.168.31.11
- 22:32:46 AdGuard active
Mode transition PASS: 6s failover, 14s recovery. Actual uncached DNS through router during fallback, IPv6 client DNS advertisement, dnsmasq PID continuity, independent watchdog, firewall reboot/reload, full reboot and rollback remain unverified. Do not label full system accepted.

## Remaining integration
Reconcile feature branches against main, remove obsolete Blocky components only after checking shared dependencies, preserve installed configuration without credentials in Git, provide reproducible installers and protected backups, panel summary via authenticated read-only usage of AdGuard API (no browser credentials), bounded runtime probes and safe rollback. LF packaging. No live changes until operator authorizes UAT. Verify commit and remote branch tip.
