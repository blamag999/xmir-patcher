# CR8806 candidate activation and UAT
HOLD MERGE / NO RELEASE. Only run with local operator/SSH and a known recovery path.
Prerequisite TX3 LAN DNS is working, restricted to CR8806 and independent of router DNS.
1. Read docs/TX3-DNS-FAILOVER-INVENTORY.md. Verify existing DNS config and no pending UCI edits. Inspect init ordering: tx3-dns START=15 must precede dnsmasq; if not, do not activate.
2. Check BusyBox nslookup response format for direct queries to TX3, both public servers. Probe parser requires an IPv4 answer after Name/answer line. If incompatible, stop and adjust before cutover. Fixed-name probe can mask upstream outage via cache.
3. Copy candidate folder to router. Run sh test-state.sh; inspect shell syntax; run sh install.sh --activate only after the preceding gates pass. Initial activation restarts dnsmasq once.
4. Confirm generated config uses dedicated resolver file, LAN local name resolution, DHCP leases, IPv4/IPv6 clients, UDP and TCP queries. Inspect /tmp/tx3-dns/mode; check real upstream selection using query evidence, not mode alone.
5. Switch off TX3, stop Blocky, unplug LAN, recover. Measure actual transition; target <=12 seconds, not guaranteed. Test public DNS failure and WAN fallback; verify actual WAN resolver addresses. Fixed probe cannot prove upstream reachability when cached.
6. Kill controller, suspend it and check guard; reboot CR8806 before TX3, verify initial fallback. If either boot order or polling behavior is wrong, roll back. Dual simultaneous supervisor failure is not guaranteed safe.
7. Roll back with sh /opt/tx3-dns/rollback.sh, verify original resolver and network. Keep rollback artifacts until final acceptance.
8. Record resource usage, timings, source SHA, all observed failures. No main merge until owner approves.
