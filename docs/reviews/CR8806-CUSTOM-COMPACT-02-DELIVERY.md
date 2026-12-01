# CR8806-CUSTOM-COMPACT-02 — Implementer delivery / independent-review handoff

Date: 2026-12-01
Status: **IMPLEMENTED ON TASK BRANCH — NEEDS INDEPENDENT REVIEW AND REAL CHROME/ROUTER UAT**
Branch: `task/CR8806-CUSTOM-COMPACT-02`
Parent: `task/CR8806-CUSTOM-BENTO-01`
Source of truth: `docs/plans/CR8806-CUSTOM-COMPACT-02.md`
Policy: **HOLD MERGE / NO DEPLOY / NO ROUTER CHANGES**

## 1. Scoped implementation

- `data/custom_ui/custom.htm`: visible name `CR8806 Control Center`; centered 1200px layout; six top KPI cells (CPU, RAM, temperature, uptime, monthly RX and monthly TX), desktop 2-column layout and compact responsive fallback. Left: services, SSH/Telnet read-only indicators, WAN Watchdog. Right: DNS/WAN, Google Sheets status/manual existing sync controls, Quick Tools. Full-width closed-by-default Advanced: router health, device tools, supplemental services, network details, diagnostics, Wi-Fi, backup and firmware.
- Existing IDs, LuCI URL `/web/custom`, controller path, manual Google Sheets push and saved settings preserved. No browser polling introduced. Device list and detailed network data are not read on initial load.
- Service table split into main services (Telemetry, ISP Services, OTA, UPnP) and supplemental controls under Advanced. Xiaomi Home is displayed as **status-only**: the existing backend does not expose a supported Xiaomi Home toggle; implementing a new one risks remote-management functionality. This is a **functional deviation from an illustrative early UI sketch** and must be explicitly reviewed, not concealed.
- `custom.lua` and `custom_ctl.sh`: reject SSH/Telnet toggling through the Custom Panel's direct and generic shell paths; bulk Restore skips these two. Read-only statuses retain their existing probes. No modification to Dropbear/Telnet actual boot config. Old per-service SSH/Telnet snapshots may still exist and are not deleted.
- Wi-Fi Country remains in Advanced with current->requested confirmation and a fresh post-operation `status` read; an unverified result is shown as unverified, not confirmed success.
- `data/lang_patch.sh`: navigation visible text only; updates new and already-installed `Custom Panel` label without changing Lua route or installer/mount behavior.
- HTTPS option disabled read-only in the panel; other optional firmware changes request confirmation; drop cache UI removed.

## 2. Independent static evidence (this session)

- JavaScript syntax parsed successfully through a JavaScript `Function` constructor after extracting the inline script.
- No repeated HTML IDs.
- Matched opening/closing `div`, `section`, `details`, `table`, `tbody` counts in the assembled panel.
- Required IDs and bindings present for metrics, services, DNS, Google Sheets, device manager, diagnostics and network details.
- Verified SSH/Telnet not present among toggle-service UI groups, and both Lua and shell deny those mutations.
- Confirmed Advanced initially closed, no drop-cache button, no `setInterval` polling, and 1200px CSS.
- 30/30 scoped static assertions passed; **these are not functional browser tests or shell/Lua runtime tests**.
- GitHub compare scoped to 4 tracked implementation files: `custom.htm`, `custom.lua`, `custom_ctl.sh`, `lang_patch.sh`, before this delivery markdown.
- No changes to `traffic_stat.sh`, `google_dashboard/Code.gs`, `google_dashboard/Dashboard.html`, cron, Google Sheets queue or 5-minute collection / 30-minute push.

## 3. Open verification gates (NOT PASS)

1. Independent reviewer inspect source-level shell/Lua authorization, lifecycle and mutation safeguards, including crafted `toggle_service name=ssh/telnet`, `restore_service`, `restore_services`, `apply_recommended` and possible direct shell use. Preserve any essential recovery CLI outside the panel.
2. Chrome UAT at 1920x1080, 1366x768 and 390x844: proper DOM, wrapping, keyboard focus, no clipped controls or accidental page scroll issues. Verify six KPIs in a **single desktop row**; ensure Advanced not duplicated and service/Google Sheets controls usable.
3. Operational read-only verification that 5-minute collector and 30-minute Google push are unchanged, that backend still returns accurate service status and that firmware/runtime is unaffected. Do not change cron to test.
4. Interactive UAT: DNS, allowed service toggles, Watchdog, Google Sheets status and manual Push Now, country confirmation cancellation and verified apply, optional devices WOL/Trust/Pause/Resume, IP diagnostic and backup.
5. Test error and stale cases (offline, rejected POST, pending request, refreshing while open/closed, missing status). Determine whether the existing router's Xiaomi header label path actually updates under the installed patch.
6. UI naming and list of allowed toggles: verify owner's acceptance of Xiaomi Home remaining status-only rather than adding a new dangerous backend service action.
7. Perform real shell `sh -n`, Lua compile/parse if tools are available and targeted local regression tests before reviewer verdict. No local source checkout or authenticated hardware was available in this session, so these are **unverified**.

## 4. Rollback & ownership

No Router was modified. Restore preceding candidate branch versions of these 4 files or revert the Compact-specific commits; preserve original `/web/custom`, persisted `/data/xmir_custom`, service backups and existing telemetry. The user has not authorized merge into `main` or deployment. **HOLD MERGE / NO DEPLOY** until independent APPROVE and owner hardware UAT.

## 5. Review verdict requested

Independent Reviewer: **APPROVE / REQUEST_CHANGES / BLOCKED**, with per-finding evidence. Do not assume the static checks are equivalent to Chrome acceptance.
