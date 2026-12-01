# CR8806-CUSTOM-COMPACT-02 — Owner-approved design and implementation contract

Status: **DESIGN FROZEN — DOCUMENTATION ONLY / HOLD IMPLEMENTATION REVIEW / NO MERGE / NO ROUTER DEPLOY**
Date: 2026-12-01
Repository: `blamag999/xmir-patcher`
Working branch: `task/CR8806-CUSTOM-BENTO-01`
Predecessor: `docs/plans/CR8806-CUSTOM-BENTO-01.md`
Target: Xiaomi CR8806, stock ROM 6.2.33, Chrome.
This document supersedes the BENTO-01 layout, feature placement and Cloud Sync interval **only**; existing implementation/safety/rollback contracts remain in force where not contradicted.

## 1. Frozen owner decisions

1. Max content width **1200px**, horizontally centered. Desktop **two columns**, not three; compact card spacing and minimal visual scanning. Responsive fallback: one column for narrow displays; six metrics may wrap appropriately. No clipping on Chrome 1920x1080, 1366x768, 390x844.
2. One full-width KPI strip in this exact order: **CPU, RAM, temperature, uptime, monthly download (RX), monthly upload (TX)**. RX/TX are monthly totals, **not** real-time line rates. No duplicate traffic card.
3. **Left column**: compact service switches for Xiaomi Home, Telemetry, ISP Services, OTA, UPnP; **SSH and Telnet status-only** (ON/OFF/UNKNOWN), never a switch. WAN Watchdog OFF/Monitor/Auto control follows with confirmation for potentially disruptive Auto mode. Advanced services collapsed.
4. **Right column**: WAN/network/current DNS + ISP/AdGuard/Cloudflare/Google/Quad9 choices; Google Sheets status/queue/last successful acknowledgement/push now/link to Dashboard; compact Public IP/NAT + Backup shortcuts.
5. Full-width **Advanced** at bottom, collapsed by default: System (RAM available, SUnreclaim, Conntrack, process list, collection cron), devices (Trust, Pause/Resume, WOL), supplementary services, detailed network/diagnostics, Wi-Fi channel/country, firmware settings, Google Sheets URL/token/queue maintenance, service Restore. Lazy-load heavy details only when expanded. Preserve saved data and safeguards; do not render duplicate stock device inventory by default.
6. **SSH and Telnet**: status display only throughout Dashboard and Advanced. Remove the Custom Panel's SSH/Telnet mutation controls, browser event handlers, API branches/parameters and backend action handlers; reject direct attempts to mutate these two services **at the Custom Panel backend**, not merely hide switches. Preserve read-only status probes and **do not modify** actual Dropbear/Telnet initialization, persistent SSH patch, system firmware or existing SSH/Telnet state. Check generic `toggle_service` / `restore_services` / `apply_recommended` paths for inadvertent SSH/Telnet mutations; narrow/remove controls without breaking unrelated service behavior. Preserve access and rollback.
7. **Wi-Fi Country**: may change CN / US / AU **only inside Advanced** after explicit confirmation with current -> target values and warnings about temporary disconnection, channel/power/regulatory effects. Cancel performs **zero mutation**; failed change reports error without claiming success; verify applied region after change. Do not change region on page load. Local regulatory compliance remains user responsibility; do not claim every listed region is legally permissible.
8. High-impact actions: firmware/bootloader/mount edits are excluded. HTTPS management and other access-affecting controls are read-only unless separately reviewed. OTA switch, service restore, Watchdog Auto, Wi-Fi scan, destructive queue clear and similar actions require scoped confirmation; prevent unsafe toggles during uncertain state. Drop RAM cache button removed.
9. Data lifecycle: **Load Once + Manual Refresh**; no browser polling of CPU/RAM/temp/uptime/status/devices/network. Re-fetch only affected domain after mutation. Never call device inventory on initial page load/general Refresh.
10. Google traffic: **collect every 5 minutes**, **push every 15 minutes (3 successful collection ticks)**, normally 3 samples/push and 96 pushes/day when healthy. Keep queue and in-flight in RAM; preserve sample IDs, ACK-only deletion and existing retries; never clear unacknowledged data as routine compaction. Do not create periodic NAND writes. Observe that RAM queue is lost on reboot/power failure, so up to roughly 15 min of not-yet-ACKed data may be lost in a healthy connection, and more during outage; never claim zero loss. Trigger interval is contingent on the actual five-minute scheduler; validate cron in router.
11. Keep `/data/xmir_custom` persisted configurations, Google Sheets cron collector, view link, service backups, device state and security protections. Changing the Google Sheets push timer must not disable or reset the collector. Cap queue memory in a separately tested, loss-aware way; preserve/flag in-flight batches. No changes to server schema without necessity.

## 2. Layout reference (schematic, no real values)

```text
[ Custom Panel | WAN · NSS | Last updated | Refresh                     ]
[ CPU     RAM     TEMP     UPTIME     MONTH RX     MONTH TX             ]
+-------------------------------+-------------------------------------+
| ROUTER SERVICES               | NETWORK / DNS                       |
| Xiaomi Home    [switch]       | WAN / current DNS / DNS presets     |
| Telemetry      [switch]       +-------------------------------------+
| ISP Services   [switch]       | GOOGLE SHEETS                       |
| OTA            [switch+confirm]| sync status / queued / last ACK     |
| UPnP           [switch]       | Push now / dashboard                |
| SSH            ON (read only) +-------------------------------------+
| Telnet         OFF (read only)| QUICK TOOLS                         |
| [Advanced services collapsed] | Public IP / NAT · Backup            |
+-------------------------------+-------------------------------------+
| WAN WATCHDOG (left column)    |                                     |
+-------------------------------+-------------------------------------+
| ADVANCED (full width; collapsed by default)                           |
+------------------------------------------------------------------------+
```

## 3. Existing code evidence and likely work areas

- `data/custom_ui/custom.htm`: current BENTO-01 3-column UI and JS actions.
- `data/custom_ui/custom.lua`: LuCI controller for `/web/custom`, `/web/custom/api`, `/web/custom/backup`; inspect the full dispatcher before modifying permissions and action allowlists.
- `data/custom_ui/custom_ctl.sh`: `toggle_service` and restore/apply code; verify SSH/Telnet mutation paths and service status separately.
- `data/custom_ui/traffic_stat.sh`: currently samples 5 min, pushes after **6 ticks = 30 min** in Cloud mode, 48 rows max batch, queue/in-flight in `/tmp`, compaction begins above 576 queue rows. Change threshold to **3 ticks**, targeted regression required.
- `google_dashboard/Code.gs`: ingest and ACK semantics; preserve API contract.
- `CR8806_CUSTOM_PANEL.md` and `docs/CR8806_HYBRID_FLASH_RAM_HANDOFF.md`: recovery and mount constraints.

## 4. Implementation / verification sequence (not authorized by this documentation commit)

1. Snapshot branch SHA, existing config and runtime behavior; implement compact layout and no polling. Preserve single active element ID and accessibility/focus.
2. Inventory all SSH/Telnet mutation entry points. Enforce backend fail-closed for the Custom Panel **without** touching system ssh/telnet or preventing read-status. Regression: crafted POST `toggle_service name=ssh/telnet` and indirect mutation paths cannot change state.
3. Add Wi-Fi Country confirmation, false/cancel/no-response safety, and post-write verification. Preserve feature availability in Advanced.
4. Change Google Sync to 15 min (3 ticks), test no duplicate push, ACK/retry preservation, multiple reboots, WAN outage/queue bounds and no NAND traffic writes. Report true limitations.
5. Chrome desktop/mobile + router read-only resource baseline; test all permitted controls including services, DNS, Google Sheets, WOL/Pause/Resume, backup and Watchdog.
6. Independent reviewer verdict and hardware UAT before any merge/deploy. Avoid CI/GitHub Actions; run only affected local tests.

## 5. Stock Xiaomi web UI — decision boundary (not authorized scope)

- **Custom Panel changes are lower risk** because they use separately registered LuCI view/controller under `web/custom`, but mistakes can still affect browser rendering and API controls; backup/rollback required.
- **Stock Xiaomi visual changes** to copied Lua templates/CSS/images on a verified RAM overlay could be feasible; do not assume all stock JS is cosmetic. Requires inventory of actual ROM routes/assets, target file/diff, test of login, WAN/LAN, Wi-Fi, devices and recovery.
- **Stock UI functional edits** to controllers, auth/session, JS API requests, XQFeatures, init scripts or routing are higher risk; no approval to modify. Do not overwrite squashfs ROM, replace whole stock bundles, disable Xiaomi Home management or change bind mounts without separate review.
- For a future stock-theme task: keep the stock UI available, prefer additive CSS/isolated template modifications, use reversible RAM-only test with exact file backup + hash, retain SSH access, verify restore after reboot and minimize memory cost. Separate Task Card and independent review required.

## 6. Acceptance

- [ ] 1200px centered two-column desktop and full-width six KPI strip; monthly RX/TX clearly labeled.
- [ ] No service mutation of SSH/Telnet via Custom Panel UI, direct API or indirect bulk paths; statuses remain accurate.
- [ ] Country selector confirmation, cancel no-op, post-apply verification.
- [ ] 5-minute sampling, 15-minute push; retry/ACK semantics preserved; outage/reboot limitations documented.
- [ ] No background browser polling, no initial device inventory fetch; Advanced lazy.
- [ ] No unintended mutation to router configs, `/data/xmir_custom`, ROM, firmware, mounts or Google Sheets history.
- [ ] Targeted local tests + Chrome device UAT + independent approval; HOLD MERGE / NO DEPLOY.

**Documentation-only checkpoint. No code change or Router modification authorized by this commit.**
