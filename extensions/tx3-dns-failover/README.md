# CR8806 / AdGuard Home DNS failover
Candidate only; HOLD MERGE / NO DEPLOY.
See docs/ADGUARD-DNS-FAILOVER-UAT.md for the measured 6s / 14s state transitions. The device-installed prototype is not identical to this repository candidate.
Two states, TX3 192.168.31.11:53 and fixed AdGuard public DNS fallback. Preserve WAN resolver, DHCP, NAT and LAN local DNS. Direct TCP DNS probe uses BusyBox timeout -t, nc and hexdump (not nslookup). Cached example.com answers do not prove upstream connectivity.
Run `sh test-candidate.sh`, inspect scripts, then use `sh install.sh --activate` only with local operator approval. The same command performs a guarded fresh install or an in-place upgrade of an owned `/opt/tx3-dns` installation. Rollback: `sh /opt/tx3-dns/rollback.sh`.

The controller starts in fallback, probes every three seconds, switches after 2 failures / 3 successes, and the independent guard restores fallback at a 15-second stale heartbeat. Resolver changes are atomic runtime writes; ordinary transitions do not reload or restart dnsmasq and do not write flash. Installation and rollback each restart dnsmasq once when changing its persistent resolver-file option. DHCP, NAT and firewall are outside this extension.

Only the measured state transitions are PASS: 6-second failover and 14-second recovery. Uncached DNS during fallback, watchdog hang, dnsmasq PID continuity, cold reboot, IPv6 client DNS, firewall reboot/reload and rollback remain unverified hardware UAT. Do not change a router until approved.
