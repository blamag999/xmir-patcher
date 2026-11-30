# CR8806-CUSTOM-BENTO-01 — Implementation Delivery (2026-12-01)

Status: **IMPLEMENTED ON TASK BRANCH / STATIC REVIEW ONLY / HOLD MERGE / NO DEPLOY**
Plan: [docs/plans/CR8806-CUSTOM-BENTO-01.md](../plans/CR8806-CUSTOM-BENTO-01.md)
Base: `main@c3c39e53add139b0d59f733a97bb5d5f70b7d58f`.
Branch: `task/CR8806-CUSTOM-BENTO-01`.

## What changed

| File | Implemented |
| --- | --- |
| `data/custom_ui/custom.htm` | Single 3-column Bento layout with CSS breakpoints at 1366px and 900px; wider 1840px desktop container; compact WAN/DNS/NSS header, health and network cards, monthly traffic and optional device-management card, services/advanced tools. |
| `data/custom_ui/custom.htm` | Existing page entry calls `panel_overview` + `status`; no automatic overview/status polling. Global Refresh is manual. Expensive process list and network settings are conditional on open sections. |
| `data/custom_ui/custom.htm` | No default Custom Panel device inventory or second `misystem/devicelist` request. Optional Trust/Pause/Resume/Wake-on-LAN manager loads on expansion and has a scoped Refresh button. In-flight device results ignored when manager closes; state/DOM cleared on close. |
| `data/custom_ui/custom.htm` | Existing CSS/controls, service confirmation, device pause/trust storage, sync, Wi-Fi, firmware, backup, diagnostics preserved. Compact DNS buttons and scrollable processes/service/device list. Vietnamese UI labels with technical English. |
| `install_lang.py` | Compile/upload only `base.en.po`; fail if English source missing. Russian remains in repo as source but is no longer bundled by this path. |
| `data/lang_install.sh` | Consume only `base.en.lmo` if required. Preserve existing firmware/backup files. |
| `data/lang_patch.sh` | Register only the additional English locale. Supports firmware-supplied English when package English is skipped; does not delete existing Russian or Chinese locale dictionaries. |

## Verified by inspecting task-branch GitHub content

- [x] `custom.htm` JavaScript syntax parsed successfully with the embedded LuCI API URL expression replaced by a placeholder; no execution.
- [x] HTML static tags balanced (div, section, details, summary, table, button, main), excluding embedded JS HTML snippets.
- [x] HTML `id` attributes unique; all mandatory JS functions present, including `refreshOverview`, `refreshStatus`, `renderSystem`, `renderSettings`, and device helpers.
- [x] Poll schedules using `pollTimer` and `overviewTimer` absent; one-shot delayed recheck after service action retained.
- [x] Initial render and global Refresh do not invoke `refreshDevices` or `misystem/devicelist`.
- [x] `status` endpoint in `custom_ctl.sh` returns both `sys` and service settings. `panel_settings` does **not** return populated `sys`; implementation corrected to use `status`.
- [x] No changes to `custom_ctl.sh`, `custom.lua`, `traffic_stat.sh`, Google Sheets or cloud dashboard.
- [x] No Router deployment or persistent Router state modification performed.

## Not yet verified / acceptance blocked

- [ ] Live CR8806 smoke: Lua render, status/WAN/DNS/RAM/temp, service actions, DNS, device Trust/Pause/Resume/WoL, Wi-Fi, sync and backup. **No SSH device/runtime access in this execution.**
- [ ] Chrome actual viewport screenshots at 1920×1080 (100% zoom), 1366×768 and 390×844; internal scroll, keyboard focus, Xiaomi header/footer.
- [ ] Request-count instrumentation: expected at entry ~2 API calls (`panel_overview`, `status`) plus `effective_network` when DNS expanded; **not measured**.
- [ ] Router RAM: before/after `MemAvailable`, `SUnreclaim`, `du -sk` for tmp mirrors and RSS; **not measured**.
- [ ] `lang_install.sh` + `lang_patch.sh` full installer runtime on stock and stock-English ROM variants; requires controlled test setup and rollback.
- [ ] English language selection and recovery after reinstall/reboot; do not delete Russian assets or ROM locales solely to save space.
- [ ] Hybrid Flash+RAM rewrite deliberately deferred to the separate hardware-gated design. **Do not change mounts based only on this UI work.**

## Risk and deployment policy

1. The default single-screen geometry still requires real Chrome/UAT. Do not assume 950px height or 1920×1080 monitor equals 1920×1080 browser viewport.
2. The new panel's `status` read is heavier than `panel_system` alone but supplies system + settings in one request. It is only issued on entry/Refresh or affected actions; verify router latency and peak RSS in UAT.
3. The optional device manager still uses existing `devices` inventory API when explicitly opened. That is necessary for Trust/Pause/Resume authorization; it does not run on entry.
4. Removing Russian from newly uploaded package will **not necessarily reduce active RAM**. The full directory tmpfs mirrors remain unchanged; the Hybrid project must provide measured evidence and safe rollback before any mount change.
5. Existing installed Russian locale settings are not removed automatically to protect existing installations.
6. No merge to `main`, no Router deploy, no cron/collector or production changes until independent reviewer and hardware checks are completed.

## Targeted follow-up checklist

- Review `git diff main...task/CR8806-CUSTOM-BENTO-01` restricted to four changed implementation files and this documentation.
- Run browser regression on real, authenticated stock Xiaomi LuCI. Confirm no JSON errors and that no API responses leak secrets.
- Validate all mutation protections and live device state before approval.
- Measure true memory/request benefits; close any findings before merge.
