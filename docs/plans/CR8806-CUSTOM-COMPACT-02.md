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
10. Google traffic — **EXPLICIT FREEZE**: preserve the existing **5-minute collection** and **30-minute push (6 ticks)** exactly as implemented. Do not change the collector, push scheduler, samples per batch, retry/ACK/idempotency/compaction/queue and in-flight behavior, NAND-write policy, cron, Google Apps Script, or server/dashboard data pipeline. Queue is currently RAM-backed, so unsent data may be lost on reboot/power failure; this acknowledged limitation does not authorize redesign in Compact v2.
11. Preserve `/data/xmir_custom` persisted configurations, Google Sheets cron collector, view link, service backups, device state and security protections. **Do not change the Google Sheets push timer or queue memory-management/retention logic.** Changes to the Dashboard may only affect presentation and on-demand read-only status; existing explicitly requested manual Push Now behavior remains available without modifying its implementation.

### Owner amendment — background-data freeze (2026-12-01)

The owner reversed the previous 15-minute proposal. **The source-of-truth requirement is 5-minute collection / 30-minute Google Sheets push, with zero changes to the current background implementation.** This amendment overrides all prior 15-minute references in conversations and draft plans. Performance work shall target static UI resources, browser request behavior and optional/Lazy Advanced sections; Hybrid migration may change packaging/mounting of *static assets only*, and must not alter collector execution, Google Sheets sync, queue durability, cron or operational settings. Any independent background pipeline proposal requires a new task and explicit approval.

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
- `data/custom_ui/traffic_stat.sh`: currently samples 5 min, pushes after **6 ticks = 30 min** in Cloud mode, 48 rows max batch, queue/in-flight in `/tmp`, compaction begins above 576 queue rows. **Do not change** this threshold or any part of the collector/push code.
- `google_dashboard/Code.gs`: ingest and ACK semantics; preserve API contract.
- `CR8806_CUSTOM_PANEL.md` and `docs/CR8806_HYBRID_FLASH_RAM_HANDOFF.md`: recovery and mount constraints.

## 4. Implementation / verification sequence (not authorized by this documentation commit)

1. Snapshot branch SHA, existing config and runtime behavior; implement compact layout and no polling. Preserve single active element ID and accessibility/focus.
2. Inventory all SSH/Telnet mutation entry points. Enforce backend fail-closed for the Custom Panel **without** touching system ssh/telnet or preventing read-status. Regression: crafted POST `toggle_service name=ssh/telnet` and indirect mutation paths cannot change state.
3. Add Wi-Fi Country confirmation, false/cancel/no-response safety, and post-write verification. Preserve feature availability in Advanced.
4. **No changes to Google Sheets background data pipeline**. Verify repository diff does not touch `traffic_stat.sh`, `google_dashboard/Code.gs`, Apps Script data/dashboard processing, installer cron schedule, queue/in-flight or ACK/retry code. Preserve read-only sync status and existing manual Push Now UI.
5. Chrome desktop/mobile + router read-only resource baseline; test all permitted controls including services, DNS, Google Sheets, WOL/Pause/Resume, backup and Watchdog.
6. Independent reviewer verdict and hardware UAT before any merge/deploy. Avoid CI/GitHub Actions; run only affected local tests.

## 5. Unified product identity and Hybrid Flash + RAM architecture

**Owner direction (2026-12-01): merge the Compact v2 feature delivery with a separately gated Hybrid RAM optimization. Design only at this checkpoint; no production edits or router deploy.**

### 5.1 Product name

- **English product/UI name: `CR8806 Control Center` (CCC).**
- **Vietnamese UI label: `Trung tâm điều khiển CR8806`.**
- Keep the existing `/web/custom`, `/web/custom/api`, view/controller filenames, persisted paths, script paths and external bookmarks unchanged for backward compatibility. Rename only visible title/navigation and relevant documentation at first; any route migration requires a separately scoped compatibility plan.
- The product uses a single compact two-column 1200px dashboard, six KPI cells, service controls on left, network/sync/tools right, read-only SSH/Telnet, confirmed Wi-Fi region change, Google sampling 5m / sending 30m (unchanged); see Sections 1–4 above.

### 5.2 Correct interpretation: immutable ROM + sparse overrides

The goal is **not** "don't load interface files into RAM at all": Linux may cache original ROM-backed files when accessed, and processes retain normal runtime memory. The actionable goal is **avoid duplicating entire static ROM directory trees into `/tmp`**. Leave unchanged files in read-only ROM (squashfs), and expose only necessary edited/new files via small Flash-backed release assets and minimal reversible mounts or a verified alternate loader path.

```text
Read-only ROM (/rom, squashfs)
    ├─ unchanged LuCI code/templates/assets ----------------> read from ROM
    └─ untranslated text embedded in some templates/JS ------> targeted patch once
Persistent writable overlay (UBIFS, /overlay, /data shares one filesystem)
    ├─ versioned release: targeted patched templates + controller/view + dictionaries
    ├─ manifest / hashes / rollback + immutable previous release
    └─ persistent user config in /data/xmir_custom (separate from release)
RAM (/tmp, tmpfs)
    ├─ only necessary runtime cache, locks, traffic samples, queue and in-flight
    └─ optional temporary activation/test mounts; NO bulk ROM mirrors
LuCI runtime
    ├─ reads unmodified files directly from ROM / normal union root
    └─ resolves only changed or newly added files through tested minimal mount strategy
```

**Existing device evidence, not theoretical savings:** `docs/CR8806_HYBRID_INVENTORY.md` on `task/CR8806-HYBRID-AUDIT-01` measured `/tmp/_usr_lib_lua_luci` **3,896 kB**, `/tmp/_usr_share_xiaoqiang` **60 kB**, third `/tmp/_usr_lib_lua_xiaoqiang` mirror absent in that configuration, and `/overlay` **17,684 kB free** at the time. These are single-instance measurements, not a promised amount of RAM recovered. `/data` and `/etc/crontabs/patches` share that same `/overlay` capacity; never double-count free space. No filesystem change may proceed without an updated peak-flash budget (current release + previous known-good + candidate staging + snapshots + safety reserve).

### 5.3 Localization — dictionaries first, without per-language full copies

- Preserve the **original ROM languages** and access to the original Chinese recovery locale. New languages: use single shared translatable templates, `base.en.lmo` and (to be created and verified) `base.vi.lmo`, not duplicate Chinese/English/Vietnamese HTML trees. Source repo currently has `data/base.en.po`, `data/base.ru.po` and **no `data/base.vi.po`**; translation coverage is not complete by assumption.
- **Existing LuCI translation markers** `<%:source text%>` can select localized strings from LMO; **plain hard-coded Chinese/other labels and JavaScript literals cannot automatically be replaced by adding an LMO**. Inventory these exact strings and minimally adapt only affected templates or JS to use LuCI i18n/locale data. A per-page script dictionary is acceptable when LuCI template markers cannot safely reach JS, but require escaping and CSP compatibility tests.
- Once text is externalized, language selection should load only the language catalog + shared assets; must not require separate full-page trees. Locale switch and fallback to ROM original need a functional test. The new Control Center's visible labels, dynamic errors and confirmation dialogs should follow the same localization contract.
- Keep English and Vietnamese as supported added locales; do not delete stock translations or blindly remove the existing RU source. Treat language packaging as separate from runtime memory savings. Zero extra RAM is not guaranteed: dictionaries themselves and active page/process caches consume memory.

### 5.4 Minimal mount/activation strategy and prohibitions

- Inventory all current `sed` modifications from `data/lang_patch.sh` and XQFeatures conditional wrapper, with exact model/ROM hashes and whether destination files exist.
- **Existing destination file:** candidate immutable corrected file -> tested single-file bind mount if compatible and safe; do not bind blindly over a file with different ROM hash.
- **New view/controller/dictionary with absent destination:** single-file bind is **not enough** to make a missing target appear on a read-only directory. Validate the smallest viable subdirectory replacement/other loader mechanism (e.g. `controller/web`, `view/web`, `i18n`) while preserving its original files, symlinks, permissions and subdirectories. Do not claim `overlayfs` can be nested on this kernel without real proof.
- **XQFeatures:** only activate a guarded, reversible wrapper when a supported override is actually configured. Never mirror the full module tree just to change one module.
- Build one ROM/version-specific manifest of source/target path, presence, source hash, candidate hash, permissions, activation order and rollback action. Versioned, non-destructive migration from existing full RAM mirror; old mount is not removed until new controller, locale and SSH recoverability are verified.
- No writes to ROM / MTD / U-Boot, no system firmware patches, no forced reboot, no modification to SSH/Telnet, WAN, LAN, Wi-Fi, Mesh, or background traffic cron as an incidental effect.
- Fail closed on hash mismatch, mount failure, insufficient persistent free space, lock collision or boot reentry. Recovery must function without the Control Center UI and must restore the old working release or original ROM-visible resources. No arbitrary `umount -l` or deletion of mount trees while live.

### 5.5 Phased delivery inside this task, with hard gates

**Stream A — Compact v2 + product rename (lower risk):** deliver layout, authorization-safe controls, Wi-Fi Country confirmation, Google Sync status UI only (collector/push unchanged), responsive UI and targeted tests. No Hybrid activation/mount edits.

**Stream B — Hybrid package design/fixture (higher risk):** reuse the approved audit/inventory on `task/CR8806-HYBRID-AUDIT-01`, independently validate exact ROM fixture, hashes, minimal targets, translations, memory/flash budget, rollback and uninstall. Implement only in isolated candidate/staging after design and owner approval; do not merge arbitrary in-progress Hybrid branch history into the UI task.

**Integration Gate:** combine A+B **only after** B's mount strategy has independent review and owner-authorized lab evidence. If B fails or is not ready, release A separately using the existing safely tested installation path; never block recovery or quietly convert a UI update into a live filesystem experiment. Keep HOLD MERGE / NO DEPLOY at this checkpoint.

## 6. Acceptance

- [ ] 1200px centered two-column desktop and full-width six KPI strip; monthly RX/TX clearly labeled.
- [ ] No service mutation of SSH/Telnet via Custom Panel UI, direct API or indirect bulk paths; statuses remain accurate.
- [ ] Country selector confirmation, cancel no-op, post-apply verification.
- [ ] Existing 5-minute sampling and 30-minute push unchanged; queue/in-flight, retry/ACK and cron preserved; outage/reboot limitations documented.
- [ ] No background browser polling, no initial device inventory fetch; Advanced lazy.
- [ ] No unintended mutation to router configs, `/data/xmir_custom`, ROM, firmware, mounts or Google Sheets history.
- [ ] Targeted local tests + Chrome device UAT + independent approval; HOLD MERGE / NO DEPLOY.


- [ ] Visible brand is CR8806 Control Center / Trung tâm điều khiển CR8806, but legacy routes and existing persistent configs still work.
- [ ] Immutable original ROM assets remain readable without full copies in RAM; minimal file/subdirectory override paths are justified by ROM hash and missing-file behavior.
- [ ] `base.vi.lmo` and `base.en.lmo` cover all adapted templates/JS and new Control Center dynamic strings; stock locale recovery proven on lab.
- [ ] No invented memory saving; measured multi-sample MemAvailable/Shmem/SUnreclaim and mirror footprint before/after, plus peak flash budget and safe reserve.
- [ ] Recovery independent from Control Center, verified after mount/reload/reboot/rollback/uninstall and interrupted activation, before authorizing integration or deploy.

**Documentation-only checkpoint. No code change or Router modification authorized by this commit.**
