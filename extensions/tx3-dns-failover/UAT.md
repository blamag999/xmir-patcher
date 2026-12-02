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

## Candidate hardware UAT — 2026-12-02

Hardware evidence supplied by the Owner, 2026-12-02 (+07). The active acceptance scope was IPv4. DNS over IPv6 remains unverified: the Windows Ethernet adapter had a link-local address but no IPv6 resolver. HOLD MERGE MAIN / NO RELEASE. Restore on TX3 remains deferred at the Owner's request.

- Source: `60d4a6d3d4aa72f359a5f50cebf85f3701265096`. Archive SHA-256 `1a11d1608172fd5c7b267f84b27da4fff93f328e8bda9c64784a7626abbdd3dd`, checked by reading the uploaded archive back to Windows; CR8806 lacks sha256sum.
- Protected pre-upgrade configuration backup verified readable. Candidate scripts and init required CRLF-to-LF conversion in staging. Candidate checks passed with the contention/atomicity check skipped because the live runtime directory existed. Prototype lacked the rollback init copy; the operator copied and verified the live init before the traced in-place upgrade. Installer exit 0, marker `TX3-ADGUARD-C`, controller and guard running, dnsmasq PID unchanged at 850. Primary verified at 23:21:31.
- Watchdog hang PASS: first fallback sample 23:29:28, about 14 s after the initial sample; primary observed at 23:29:36 after resume. Procd respawn PASS: controller PID 3799 → 1048, guard PID 3756 unchanged. dnsmasq PID 850 throughout.
- Actual fallback IPv4 PASS: AdGuard stopped at 23:32:51. WAN capture at 23:33:56–57 shows four unique test queries forwarded to both 94.140.14.14 and 94.140.15.15, with a reply from each to each query. Both supplied A records for www.iana.org over UDP. TCP to 94.140.14.14 returned www.icann.org A records, also observed by the Windows client through CR8806. Primary and PID 850 recovered.
- Router reboot PASS for observed state: new boot ID `004afc68-2100-47ac-a837-80474bdd20cd`, fallback with both resolvers at 23:40:24, primary at 23:41:24, controller and guard running, dnsmasq PID 2432 throughout the transition. A LAN DNS result specifically in the initial boot fallback interval was not supplied. After TX3 reboot, primary and PID 2432 persisted and LAN IPv4 DNS answered over TCP/UDP.
- Rollback smoke and public IPv4 DNS PASS: resolver restored to `/tmp/resolv.conf.auto`, dnsmasq restarted, protected backup retained, and explicit LAN query through CR8806 returned public A records. Existing DHCP lease from CR8806 was visible; lease renewal and internal DNS name resolution were not exercised.
- Final candidate reactivation PASS: fresh activation, `TX3-ADGUARD-C`, primary, dnsmasq PID 753, controller 789 and guard 790 running. Windows explicit DNS through CR8806 returned www.iana.org A records.
