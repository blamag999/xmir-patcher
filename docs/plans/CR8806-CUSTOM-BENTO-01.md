# CR8806-CUSTOM-BENTO-01 — Approved Implementation Plan

Status: **OWNER APPROVED / IMPLEMENT ON TASK BRANCH / NO ROUTER DEPLOY**
Repository: `blamag999/xmir-patcher`
Branch: `task/CR8806-CUSTOM-BENTO-01`
Baseline: `main@c3c39e53add139b0d59f733a97bb5d5f70b7d58f`
Target: Xiaomi CR8806, stock Xiaomi LuCI; validate ROM 6.2.33 and browser Chrome on actual device.

## 1. Owner decisions (2026-12-01)

1. A **single Custom Panel page**, Bento Grid, desktop proportions ~28/42/30%; responsive two columns at <=1366px and single column at <=900px. Aim to fit FHD 1920×1080 **available Chrome viewport**, measuring Xiaomi header/footer first; never clip controls.
2. **Load Once + Manual Refresh**: no background polling of CPU, RAM, temperature, uptime, status, devices, services, Wi-Fi or WAN. Load visible health/network summaries once upon entry; manual Refresh requests read-only status again. Lazy-load expensive tool details only when opened. After actions, re-fetch only the affected domain. Preserve last good data and label stale on errors.
3. **Remove the duplicated full device inventory** from the default panel. The stock Xiaomi device page remains the primary inventory; do not invent its route. Preserve Custom Panel-only Wake-on-LAN, Trust, Pause/Resume (including confirmation and rollback/persistence) behind optional detail; fetch device state only on user request, never on initial load or generic Refresh.
4. Header: Custom Panel, WAN/Internet (route presence **not** internet reachability), current DNS, NSS, last update/stale, Refresh, Drop RAM cache. No misleading WAN link-speed metric.
5. Column left: CPU/RAM/temp/uptime 2×2, memory/Conntrack/Cron/top 10 processes (details-on-demand), effective network and quick DNS ISP/AdGuard/Cloudflare/Google/Quad9 with existing protections. Middle: monthly total RX/TX & Google traffic dashboard link; optional device tools. Right: services (recommendations/restore), watchdog, Wi-Fi; Google Sheets sync, diagnostics, backup, firmware are collapsed.
6. Panel language **Vietnamese**, technical terms in English (CPU, RAM, WAN, LAN, DNS, NSS, Conntrack, Watchdog, Firmware, Wake-on-LAN). Stock Xiaomi/LuCI preferred **English**; Russian not needed in the added installation bundle. Never delete ROM language files or Chinese recovery path.
7. Prefer fewer router API calls and smaller runtime footprint. No unsupported RAM saving claims or disruption to persistent Google Sheets traffic cron / collector.
8. Preserve all existing security controls, WOL, device pause/resume, persisted aliases/trust, service preview/restore and command confirmation.

## 2. Evidence from current code

- `data/custom_ui/custom.htm`: 5 views, 1,401 lines, #bd limited to 1160px. Existing `currentView` gates all refresh logic and independent timers `pollTimer` (12s), `overviewTimer` (30s), `slowRecheckTimer`.
- `refreshDevices()` calls the Custom Panel `devices` endpoint and `refreshStockNames()` separately calls the stock `misystem/devicelist`; duplicated DOM inventory is unnecessary for default view.
- `custom.lua` retains `devices`, `device_trust`, `device_trust_current`, `device_pause`, `device_resume`, `wol` backed by `/data/xmir_custom`. Keep those API semantics intact.
- `data/lang_patch.sh` mirrors `/usr/share/xiaoqiang` and `/usr/lib/lua/luci` to tmpfs, copying `base.*.lmo`; optional third mirror managed by `custom_ctl.sh`. These may dominate router RAM relative to CSS/JS.
- Source localization files: `data/base.en.po` (~148 KiB), `data/base.ru.po` (~193 KiB). Removing RU from the **build artifact**, not ROM, only reduces package size, not necessarily resident RAM.
- `docs/CR8806_HYBRID_FLASH_RAM_HANDOFF.md` requires hardware measurements, manifest, fallback and rollback **before changing mounts**.

## 3. Implementation scope and sequence

### A — Document & baseline (required first)
- Commit this plan; pin base SHA and acceptance criteria.
- Keep task-branch changes independently reviewable, with per-change commits and a closeout report.

### B — UI layout (HTML/CSS only)
- Reuse original nodes/IDs, forms and actions; move existing sections instead of duplicating IDs.
- Desktop single Bento page, internal scroll on long optional lists only; preserve Xiaomi header/footer.
- Header badges, mini KPI grid, monthly traffic, compact service controls, network/DNS card; collapsible advanced tools.
- Mobile/fallback CSS without 100vh clipping; make all interactive controls keyboard accessible with focus outline.

### C — Data lifecycle (JS)
- One-shot initial data: `panel_overview` and appropriate system/settings sources only as needed.
- Remove repeating timers and `currentView` gating; avoid simultaneous duplicate requests and stale-response overwrite.
- Global Refresh refetches visible read-only summaries, not device inventory, health process table or unopened expensive details.
- Details trigger lazy `router_health`, `effective_network`, devices and radio list once; explicit repeat via scoped button.
- After mutation, update only related panel; handle stale/partial errors without erasing correct prior data; preserve confirmation and busy states.
- Ensure `$.ajax(global:false)` stock compatibility remains.

### D — Device deduplication
- Remove duplicate permanent device list/search and bulk rendering from default UI.
- Retain optional **Trust/Pause/Resume**, alias, Wake-on-LAN; when opened, fetch a single enriched Custom Panel `devices` response. Stock names are optional (avoid `misystem/devicelist` unless explicitly needed).
- If stock device URL is independently verified, add a safe direct link. Otherwise label manual navigation to Xiaomi original rather than guessing a route.
- Clear heavy arrays/DOM on closing optional device manager when safe; do not change persisted settings.

### E — Language / resource optimization
- Normalize visible Custom Panel labels/messages to Vietnamese without translating technical jargon.
- Keep English stock locale and original ROM fallback; RU exclusion is only for a separately verified packaging/install path. Do not rm `base.ru.po` blindly or delete ROM `.lmo`.
- Coordinate mount/image optimizations with the existing Hybrid Flash+RAM project; **no bind/mount rewrites before real hardware evidence**.

### F — Validation
- Static: no duplicate IDs, referenced elements exist, no dead `data-view`, no repeating polling `setTimeout`, no missing event handlers; HTML/Lua templates parse.
- Functional: initial view all summaries; Global Refresh one logical operation; WOL, trust, pause/resume, DNS, services, watchdog, Wi-Fi, sync, diagnostics and backup remain accessible.
- Stress: repeated Refresh cannot create overlapping duplicate API requests; disconnect/timeout keeps stale value.
- Chrome 1920×1080 at 100%, 1366×768, 390×844: no clipped controls, correct internal scroll/focus.
- Router: measure MemAvailable, SUnreclaim, top RSS, tmp mirror sizes and request count baseline/after; verify no cron/collector change.
- No GitHub Actions required; targeted local test evidence. **Only independent review may APPROVE router deployment.**

## 4. Explicit deferrals and rollback

- Changing directory mirrors, removing RO Russian files, or optimizing flash usage is blocked pending Hybrid proof, storage budget and recovery path. Check `docs/CR8806_HYBRID_FLASH_RAM_HANDOFF.md`.
- Never modify production Router/ROM/mounts, reset config, disable SSH, or delete `/data/xmir_custom` during UI development.
- Keep previous `custom.htm` and task-base SHA. Revert the task-specific UI commit / restore the prior view if acceptance fails; do not mutate persistent device or service state in rollback.

## 5. Acceptance checklist

- [ ] Bento 3/2/1 responsive, FHD viewport measured; visible content not clipped.
- [ ] No automatic polling; one-shot initial load and manual Refresh.
- [ ] Default opening / Refresh makes **zero `devices` + stock devicelist** requests.
- [ ] Optional device actions preserved; Trust/Pause/Resume retain safeguards.
- [ ] Health, networking, services, DNS, Watchdog, Wi-Fi, sync, backup preserved.
- [ ] No APIs or cron/collector scripts changed without need.
- [ ] Panel VI wording, technical English, stock EN retained; no RU ROM deletion.
- [ ] RAM/resource before/after *measured*, no invented percentages.
- [ ] Independent Chrome/Router UAT before merge/deploy.

## 6. Status policy

Task branch only. **HOLD MERGE / NO ROUTER DEPLOY** until criteria above are verified. Each remaining limitation must be recorded; an untested feature is not a PASS.
