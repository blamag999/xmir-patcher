# CR8806 / AdGuard Home DNS failover
Candidate only; HOLD MERGE / NO RELEASE.
See docs/ADGUARD-DNS-FAILOVER-UAT.md for the measured 6s / 14s state transitions. The device-installed prototype is not identical to this repository candidate.
Two states, TX3 192.168.31.11:53 and fixed AdGuard public DNS fallback. Preserve WAN resolver, DHCP, NAT and LAN local DNS. Direct TCP DNS probe uses BusyBox timeout -t, nc and hexdump (not nslookup). Cached example.com answers do not prove upstream connectivity.
Fresh install only: sh test-state.sh, inspect scripts, then sh install.sh --activate with local operator approval. Do not run on existing installation; use a separately reviewed upgrade procedure. Rollback: sh /opt/tx3-dns/rollback.sh.
Remaining UAT: uncached DNS during fallback, watchdog hang, dnsmasq PID continuity, cold reboot, IPv6 client DNS, rollback. No routine flash writes. Do not change router until approved.
