# CR8806 — Hybrid Flash + RAM / Multilingual Handoff

Status: **AUDIT FIRST / NO ROUTER CHANGES / NO DEPLOY**  
Updated: 2026-11-30 (Asia/Ho_Chi_Minh)  
Repo: `blamag999/xmir-patcher`  
Integration base (code): `main@8c8e3305efebb2139f5acc7fd7ad3c25b7e5fb2a`  
IMPORTANT: This documentation commit advances `main`; obtain the current HEAD before creating the implementation branch. Treat the above SHA as the exact *integrated code baseline*, not necessarily the latest branch HEAD.

## 1. Decisions / non-negotiable constraints

- Target: Xiaomi CR8806; observed project documentation references ROM 6.2.33, Qualcomm IPQ5000, 256 MB RAM, BusyBox 1.25.1. Confirm device/firmware from the actual router before writing.
- Goal: reduce RAM occupied by full-directory mirrors while preserving **all current Custom Panel features**, Xiaomi administration, SSH, WAN/LAN/Wi-Fi/Mesh and recoverability.
- Localize stock LuCI and Custom Panel to **Vietnamese (vi) and English (en)**; retain access to original Chinese UI as recovery fallback. Prefer **shared patched templates + language dictionaries**, not full per-language duplicate HTML trees.
- Store persistent packages, configuration and rollback assets on confirmed writable storage, preferably `/data/xmir_custom` **only if its filesystem and free space are verified**; keep ephemeral queues, locks, samples, and cache in RAM.
- **No writes to firmware partitions, U-Boot, bootloader, MTD or production router without explicit authorization**. No forced reboot, no service toggles, no mount changes as part of inventory/audit.
- Preserve service settings, Google Sheets sync, device pause/resume rules, traffic capture and original uninstall/recovery behavior.
- No speculative RAM-savings numbers; record before/after measurements on the real router.

## 2. Git baseline and merge evidence

On 2026-11-30, inspected GitHub remote:
- Before: `main@998cae15f625fd4f70ce601ab917a9498d26cc53`
- Source: `ui/custom-panel-refresh@8c8e3305efebb2139f5acc7fd7ad3c25b7e5fb2a`
- Compare: source ahead by 1 commit, behind by 0; fast-forward eligible.
- Advanced `main` with `force:false` and expected old SHA, succeeded; independent refetch confirmed `main@8c8e3305...` and comparison `main...ui/custom-panel-refresh` `identical`.
- Integrated commit changes only `data/custom_ui/custom.htm`, `custom.lua`, `custom_ctl.sh`. Adds refreshed UI and scoped endpoints `panel_overview`, `panel_system`, `panel_settings`.
- Secondary branch `ui/custom-panel-refresh` remains; it was **not** deleted.
- No recorded CI/check runs for candidate. Static inspection of HTML structure only; no CR8806 hardware/UAT evidence. Never claim those checks passed.
- No deploy or router modification during the merge.

## 3. Relevant current implementation

| File | Verified behavior / concern |
| --- | --- |
| `data/lang_patch.sh` | Copies entire `/usr/share/xiaoqiang/*` to `/tmp/_usr_share_xiaoqiang`, then directory bind mount; likewise entire `/usr/lib/lua/luci/*` to `/tmp/_usr_lib_lua_luci`. Applies numerous `sed` patches, adds translations and `custom.lua`/`custom.htm` to RAM mirror; runs `apply_boot` and `luci-reload`. |
| `data/custom_ui/custom_ctl.sh` | `apply_xqfeatures_overlay()` optionally copies entire `/usr/lib/lua/xiaoqiang/*` to `/tmp/_usr_lib_lua_xiaoqiang`, third possible RAM mirror. Many settings live in `/data/xmir_custom`. |
| `data/lang_install.sh` | Installs persistent patch assets under `/etc/crontabs/patches`; backs up original language/settings; for INSTALL_METHOD=2 registers a firewall include to invoke `lang_patch.sh`; currently sets `luci.main.lang=en`. |
| `data/lang_uninstall.sh` | Restores service settings/device pause before deletion and removes hooks/assets. Does **not** explicitly detach the two primary LuCI/xiaoqiang directory bind mounts; clean restoration may depend on reboot. New design needs verified unmount order and safe recovery. |
| `install_lang.py` | Builds .lmo from .po; `full` mode creates an extra `lang_patch_www.sh` from scanned templates; audit whether that generated patch is ever actually applied. |
| `data/base.en.po`, `data/base.ru.po` | English and Russian exist; **`base.vi.po` does not**. English dictionary has ~2,100 msgids, but this does not guarantee full translation. |
| `data/custom_ui/custom.htm` | Refreshed panel already includes numerous Vietnamese hard-coded strings and some English strings, so stock .lmo alone cannot make Custom Panel fully switch language. |
| `data/custom_ui/traffic_stat.sh` | RAM traffic database and Google Sheets queue/inflight; keep in RAM to avoid flash wear. |
| `data/custom_ui/custom.lua` | Backup exports `/etc/config` and `/data/xmir_custom` (excluding `*gsheet.conf`); must review future package size and secret exclusions. |

## 4. Must-resolve audit items (prior to implementation)

1. **Device truth / partitions:** verify model, ROM, boot mode, `/data` actual mount and persistence, file system type, available space/inodes, readonly state; check `/etc/crontabs/patches` mount. Do not presume overlayfs support or writable flash capacity.
2. **RAM baseline:** obtain `MemAvailable`, `SUnreclaim`, processes' RSS and `du -sk` for all three `/tmp/_usr_*` mirrors (distinguish missing mirror from size zero). Record results under normal use, before any cache-drop.
3. **Change inventory:** enumerate exact ROM paths patched by `sed`, plus newly created `custom.lua`, `custom.htm`, translation .lmo and XQFeatures wrapper; determine possible file bind mounts versus tiny directory overlay. A file bind mount does **not** create a missing destination file on read-only ROM.
4. **Boot/reload:** validate initialization order (firewall include/cron), idempotence, duplicate mount guard, failure propagation; preserve network service startup even if UI patch fails; `luci-reload` compatibility.
5. **Language coverage:** verify `vi` locale registration and `base.vi.lmo` compilation on target LuCI; coverage of shared HTML and JS; switching VI/EN without reboot if possible, and guaranteed Chinese recovery fallback.
6. **Migration/recovery:** deterministic rollback including unmounts, version/manifest/checksum, first-install vs upgrade, snapshots of original config, failures mid-activation, and complete uninstall; do not remove existing backups prematurely.
7. **Flash wear and privacy:** keep traffic/Google queue/locks/cache in RAM; versioned package space bounds; review backup export for credentials and package duplication.

## 5. Read-only router inventory commands (only after user provides SSH access / output)

```sh
uname -a
cat /etc/openwrt_release 2>/dev/null
cat /proc/meminfo
df -h
cat /proc/mounts
cat /proc/filesystems
du -sk /tmp/_usr_share_xiaoqiang /tmp/_usr_lib_lua_luci /tmp/_usr_lib_lua_xiaoqiang 2>/dev/null
du -sk /data/xmir_custom /etc/crontabs/patches 2>/dev/null
```

Collect outputs with time, firmware identification and whether each path exists. Redact secrets, passwords, tokens, public IP and identifiers before sharing. These commands are read-only; do not run flash writers, `mount`, `umount`, `uci commit`, `drop_caches`, `reboot`, or network-restart commands as part of the audit.

## 6. Next task — CR8806-HYBRID-AUDIT-01

**Role:** Planner / Reviewer, read-only.  
**Input:** this handoff and code baseline above; get fresh `main` SHA first.  
**Work:** examine only relevant files and command evidence; identify minimum viable implementation design and alternatives for missing ROM target files; list required hardware measurements. Do not assume runtime measurements can be obtained from the GitHub repository.  
**Output:** one audit report in `docs/CR8806_HYBRID_AUDIT.md` (or local draft if GitHub writes not authorized), including evidence, open blockers, selected strategy, recovery/rollback, acceptance criteria, and next-scoped task for implementer.  
**Gate:** HOLD IMPLEMENTATION / NO DEPLOY until real router storage/mount evidence is available and the plan is explicitly approved.

Acceptance outline for subsequent implementation (not audited/passed yet): isolated change branch from fresh main, no firmware partition writes, flash capacity verified, language switching and Chinese recovery tested, functional parity of Custom Panel, service restoration, reboot/reload/uninstall tests, Chrome UAT, and before/after RAM measurements.
