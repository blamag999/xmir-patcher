# CR8806 candidate activation and UAT
HOLD MERGE / NO DEPLOY. Only run with local operator/SSH and a known recovery path.
Prerequisite TX3 LAN DNS is working, restricted to CR8806 and independent of router DNS.
1. Read docs/TX3-DNS-FAILOVER-INVENTORY.md. Verify existing DNS config and no pending UCI edits. Inspect init ordering: tx3-dns START=15 must precede dnsmasq; if not, do not activate.
2. Confirm BusyBox `timeout -t`, `nc`, `hexdump` and `awk` match the accepted direct TCP DNS probe. Do not substitute nslookup. Fixed-name probing can mask upstream outage via cache.
3. Copy the candidate folder to the router. Run `sh test-candidate.sh`; inspect scripts; run `sh install.sh --activate` only after the preceding gates pass. Fresh activation changes the persistent resolver-file option and restarts dnsmasq once. An owned running installation is stopped, atomically upgraded and restarted without changing that option.
4. Confirm generated config uses dedicated resolver file, LAN local name resolution, DHCP leases, IPv4/IPv6 clients, UDP and TCP queries. Inspect /tmp/tx3-dns/mode; check real upstream selection using query evidence, not mode alone.
5. Stop AdGuard Home or disconnect TX3, then recover it. Preserve the measured baseline (6-second failover, 14-second recovery) and record new observations independently. Test actual uncached resolution through both fixed fallback addresses. Fixed probing cannot prove upstream reachability when cached.
6. Kill controller, suspend it and check guard; reboot CR8806 before TX3, verify initial fallback. If either boot order or polling behavior is wrong, roll back. Dual simultaneous supervisor failure is not guaranteed safe.
7. Roll back with sh /opt/tx3-dns/rollback.sh, verify original resolver and network. Keep rollback artifacts until final acceptance.
8. Record resource usage, timings, source SHA and all observed failures. Do not mark an unrun gate PASS. No merge or deploy until owner approves.
