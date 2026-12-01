# CR8806-CUSTOM-COMPACT-02 — Final approved scope

**Status: FINAL PLAN / DOCUMENTATION ONLY / HOLD MERGE / NO DEPLOY**
Date: 2026-12-01
Repo: `blamag999/xmir-patcher`
Task branch: `task/CR8806-CUSTOM-BENTO-01`
Device: Xiaomi CR8806, ROM 6.2.33, Chrome.
Replaces prior CR8806-CUSTOM-BENTO-01 layout decisions and previous drafts of this Compact v2 plan.

## 1. Final owner decision: Compact v2 ONLY

The sole deliverable is **CR8806 Control Center — Compact v2** (Vietnamese display name **Trung tâm điều khiển CR8806**). The owner explicitly **cancels the Hybrid Flash + RAM optimization** for this project release. Do not implement, integrate, or test new sparse ROM mounts, directory/file bind strategies, RAM mirror removal, release migration, flash/overlay rewrites or language extraction/i18n architecture as part of this task. Prior Hybrid audit documents remain archival references, **not implementation requirements**. Do not alter existing installation/mount/locale mechanisms. No cosmetic rework outside this Control Center is included.

Keep existing `/web/custom` routes, Lua view/controller filenames, backend identifiers, scripts, existing language setup and persisted configuration paths for compatibility. Change only the **visible product name** in the dashboard and Custom Panel navigation where applicable; retain URL/bookmark compatibility.

## 2. Frozen UX and information architecture

1. Dashboard centered, `max-width: 1200px`, desktop **two columns**, responsive single column on narrower screens; six KPI tiles on a full-width **one-row strip** on desktop: **CPU | RAM | TEMP | UPTIME | DOWNLOAD (monthly RX) | UPLOAD (monthly TX)**. Indicate RX/TX monthly totals, not realtime speeds. No duplicate traffic tile. No oversized blank cards; compact typography, buttons, padding and gutters while preserving keyboard focus and touch usability.
2. **Left column**: compact switches for Xiaomi Home, Telemetry, ISP Services, OTA and UPnP. Show **SSH and Telnet ON/OFF/UNKNOWN, read-only** — no switches. Include WAN Watchdog OFF/Monitor/Auto and optional Advanced services (collapsed). Confirm disruptive Auto/OTA/restore actions as appropriate.
3. **Right column**: WAN/current DNS and five existing DNS presets (ISP, AdGuard, Cloudflare, Google, Quad9); Google Sheets Sync status, queue count, last known successful sync when available, **existing** manual Push Now and dashboard link; compact Public IP/NAT and Backup shortcuts.
4. **Advanced** across both columns at bottom, initially collapsed: memory/Conntrack/process/collection-cron details, device tools (Trust, Pause/Resume, WOL), supplemental services, detailed network/diagnostics, Wi-Fi scan/country, firmware controls, Google Sheets configuration, queue maintenance and service Restore. Preserve current functionality and data; lazy load expensive details only when opened. Avoid initial full device inventory; Xiaomi's existing device inventory remains the primary list.
5. **Load Once + Manual Refresh**. Do not periodically poll status/CPU/RAM/temp/devices/Wi-Fi via the page. Refresh only necessary visible read-only domains after user action; avoid stale/out-of-order responses and overlapping requests.

## 3. Safety contract

- **SSH and Telnet:** remove every Custom Panel user control that can enable/disable either service. The Custom Panel backend must reject direct or indirect SSH/Telnet changes through generic service APIs (`toggle_service`, recommended/bulk paths, etc.). Keep read-only status working. Never change actual Dropbear/Telnet config, SSH persistence or their existing runtime state.
- **Wi-Fi Country (CN/US/AU):** keep change capability in Advanced, but only after a clear confirmation showing current and requested region and warning of wireless disconnection/regulatory impact. Cancel must not mutate; report failure and verify actual applied state afterward.
- Other access-impacting settings, notably HTTPS administration, should be read-only unless separately authorized; bootloader/firmware/mount modification excluded. Destructive queue clear, restore and WAN Auto require confirmations. No Drop RAM Cache button.
- Preserve route authorization, CSRF/session behavior, API validation, existing saved service/device configurations, backups and rollback. UI should fail safely if status is UNKNOWN.

## 4. Background-data pipeline: strict NO-CHANGE

Google Sheets pipeline is already operating and is **out of scope for modification**:
- Traffic collection: **every 5 minutes**, unchanged.
- Cloud push: **every 30 minutes / 6 collection ticks**, unchanged.
- Do not modify `data/custom_ui/traffic_stat.sh`, its queue/in-flight, compaction, ACK/retry/deduplication, WAN sample capture, NAND policy, Google Apps Script ingest, background cron or dashboard data processing.
- No changes to `/data/xmir_custom` settings, persisted tokens, history, saved URL, device state or service backups.
- Only change the **Control Center presentation** of existing Google Sheets status and existing manual buttons. Do not introduce browser timers or new requests to the background pipeline.
- The current RAM-backed queue can lose unacknowledged data on power loss; this is a known unchanged limitation, not authorization to redesign it.

## 5. Layout sketch (example metrics and service states are fictitious)

```text
┌───────────────────────────────────────────────────────────────────────┐
│ CR8806 Control Center                 WAN · NSS       [Refresh]       │
├───────────┬───────────┬──────────┬──────────┬──────────┬─────────────┤
│ CPU       │ RAM       │ TEMP     │ UPTIME   │ MONTH RX │ MONTH TX    │
├───────────┴───────────┴──────────┼──────────┴──────────┴─────────────┤
│ SERVICES                        │ NETWORK & DNS                      │
│ Xiaomi Home          [switch]   │ WAN / DNS / 5 DNS presets          │
│ Telemetry            [switch]   ├────────────────────────────────────┤
│ ISP Services         [switch]   │ GOOGLE SHEETS                      │
│ OTA                  [switch]   │ Status / Queue / Last sync         │
│ UPnP                 [switch]   │ [Push Now] [Dashboard]             │
│ SSH                  ● Status   ├────────────────────────────────────┤
│ Telnet               ● Status   │ QUICK TOOLS                        │
│ ▸ More services                 │ [Public IP / NAT] [Backup]         │
├─────────────────────────────────┤                                    │
│ WAN WATCHDOG                    │                                    │
│ OFF / Monitor / Auto            │                                    │
├─────────────────────────────────┴────────────────────────────────────┤
│ ▸ ADVANCED (closed initially)                                        │
└───────────────────────────────────────────────────────────────────────┘
```

## 6. Allowed files and implementation approach

Primary changes:
- `data/custom_ui/custom.htm`: visible title, layout, compact CSS, event wiring, Advanced disclosures and on-demand API lifecycle.
- `data/custom_ui/custom.lua`: ONLY necessary Custom Panel API-side SSH/Telnet mutation prohibition, state-reading safeguards, country-confirmation-related validation if necessary.
- `data/custom_ui/custom_ctl.sh`: ONLY scoped service-action allowlist hardening if required to prevent indirect SSH/Telnet changes; preserve other service behavior. Do **not** change unrelated shell logic.
- Existing navigation injection string may be changed **only** as needed for the visible Control Center label, without changing language/mount boot logic.
- `docs/` and scoped targeted tests.

Explicit exclusions: `traffic_stat.sh`, Google Apps Script/data dashboard, installers and startup scripts (except the smallest strictly necessary navigation label), language dictionaries, ROM/flash/mount logic, Hybrid-related scripts and all background collectors.

Read existing `docs/plans/CR8806-CUSTOM-BENTO-01.md` and `CR8806_CUSTOM_PANEL.md` only for current behavior, compatibility and recovery; **this file takes precedence on scope**.

## 7. Acceptance and handoff

- [ ] Centered `max-width:1200px` two-column desktop; six one-row KPI items, correctly labeled monthly RX/TX.
- [ ] Chrome 1920×1080, 1366×768 and 390×844 usable; no clipped content or duplicate HTML IDs.
- [ ] Service toggles reflect observed state; SSH/Telnet status-only with UI **and backend** rejection of changes including indirect/bulk calls.
- [ ] Wi-Fi Country requires explicit confirmation; cancel does nothing; applied state re-read.
- [ ] Advanced initially closed; costly device/system details lazy; no status polling on idle dashboard.
- [ ] Google Sheets collection 5m / push 30m unaffected; **no diff in background collectors/cron/queue/Apps Script**.
- [ ] No modification to ROM, tmpfs mirror strategy, Flash+RAM Hybrid, locale implementation, config persistence or router system mounts.
- [ ] Existing DNS, permitted service toggles, Watchdog, WOL, device controls, sync UI, diagnostics and backup still function.
- [ ] Targeted local checks only; Chrome Router hardware UAT + independent review and explicit owner approval required before merge or deployment.

**HOLD MERGE / NO DEPLOY. Documentation update does not authorize production edits.**
