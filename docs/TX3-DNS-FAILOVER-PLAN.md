# CR8806 AdGuard Home DNS failover — superseded planning note
Status: SUPERSEDED / HOLD MERGE / NO DEPLOY
Companion: blamag999/tx3-asf-monitor feature/tx3-home-server.
Preserve current NAT, DHCP, firewall, Custom Panel, traffic accounting, Google Sheets and firmware recovery. No changes to live device without separate test authorization.

## Design
This note is superseded by `docs/ADGUARD-DNS-FAILOVER-UAT.md` and `extensions/tx3-dns-failover/`. The accepted design has exactly two states: TX3 AdGuard Home at 192.168.31.11, or fixed fallback resolvers 94.140.14.14 and 94.140.15.15. It uses the accepted direct TCP DNS probe, 2 failures / 3 successes, a three-second controller cadence and a 15-second independent watchdog. There is no third-level fallback.

## Acceptance
Only failover at 6 seconds and recovery at 14 seconds have measured PASS evidence. All other hardware gates remain explicitly unverified. No merge or deploy until explicit owner acceptance.
