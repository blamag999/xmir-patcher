#!/bin/sh
# WAN Traffic Monitor for Xiaomi CR8806
# - Samples every 5 minutes in RAM (/tmp/xmir_traffic.db)
# - When Google Sheets Sync is enabled: zero NAND writes for history, batches 6 samples every 30 min via HTTPS
# - When Google Sheets Sync is disabled: syncs to /data/xmir_custom/traffic.db every 6 hours

DATA_DIR="/data/xmir_custom"
FLASH_DB="$DATA_DIR/traffic.db"
GSHEET_CONF="$DATA_DIR/gsheet.conf"
RAM_DB="/tmp/xmir_traffic.db"
STATE_FILE="/tmp/xmir_traffic.state"
TICK_FILE="/tmp/xmir_traffic.ticks"
QUEUE_FILE="/tmp/xmir_gsheet_queue.tsv"
GSHEET_TICK="/tmp/xmir_gsheet.ticks"
GSHEET_LOG="/tmp/xmir_gsheet.log"
GSHEET_LOCK="/tmp/xmir_gsheet.lock"
BOOT_ID_FILE="/tmp/xmir_boot_id"

mkdir -p "$DATA_DIR" 2>/dev/null

get_boot_id() {
	if [ ! -f "$BOOT_ID_FILE" ]; then
		if [ -r /proc/sys/kernel/random/boot_id ]; then
			cut -d'-' -f1 /proc/sys/kernel/random/boot_id > "$BOOT_ID_FILE" 2>/dev/null
		else
			date +%s > "$BOOT_ID_FILE"
		fi
	fi
	cat "$BOOT_ID_FILE" 2>/dev/null || echo "boot"
}

gsheet_get() {
	[ -f "$GSHEET_CONF" ] || return 0
	awk -F'=' -v k="$1" '$1 == k {sub(/^[^=]*=/, ""); print; exit}' "$GSHEET_CONF" 2>/dev/null
}

detect_wan_iface() {
	local iface=""
	if command -v ubus >/dev/null 2>&1; then
		iface=$(ubus call network.interface.wan status 2>/dev/null | awk -F'"' '/"l3_device":/{print $4; exit}')
		[ -z "$iface" ] && iface=$(ubus call network.interface.wan status 2>/dev/null | awk -F'"' '/"device":/{print $4; exit}')
	fi
	if [ -z "$iface" ] || ! grep -q "^[[:space:]]*${iface}:" /proc/net/dev 2>/dev/null; then
		if grep -q "^[[:space:]]*pppoe-wan:" /proc/net/dev 2>/dev/null; then
			iface="pppoe-wan"
		elif grep -q "^[[:space:]]*eth0:" /proc/net/dev 2>/dev/null; then
			iface="eth0"
		else
			iface="br-lan"
		fi
	fi
	echo "$iface"
}

read_iface_bytes() {
	local iface="$1"
	awk -v dev="${iface}:" '$1 == dev {print $2, $10; exit}' /proc/net/dev 2>/dev/null
}

init_ram_db() {
	if [ ! -f "$RAM_DB" ]; then
		if [ -f "$FLASH_DB" ]; then
			cp -f "$FLASH_DB" "$RAM_DB"
		else
			: > "$RAM_DB"
		fi
	fi
}

sample_hw_metrics() {
	# Quick CPU / RAM / Temp / Uptime / Clients / WAN IP snapshot for Cloud Dashboard
	local load1=$(awk '{print $1}' /proc/loadavg 2>/dev/null)
	local cpu_est=$(awk -v l="${load1:-0}" 'BEGIN{p=l*50.0; if(p>100) p=100; printf "%.1f", p}')
	local ram_pct=$(awk '/MemTotal:/{t=$2} /MemFree:/{f=$2} /Buffers:/{b=$2} /^Cached:/{c=$2} /MemAvailable:/{a=$2}
		END{if(t<=0){print 0; exit} if(a==0) a=f+b+c; printf "%.0f", (t-a)*100.0/t}' /proc/meminfo 2>/dev/null)
	local temp_c="0"
	for tz in /sys/class/thermal/thermal_zone*/temp; do
		if [ -r "$tz" ]; then
			local raw=$(cat "$tz" 2>/dev/null)
			if [ -n "$raw" ] && [ "$raw" -gt 0 ] 2>/dev/null; then
				[ "$raw" -gt 1000 ] && temp_c=$(awk -v r="$raw" 'BEGIN{printf "%.1f", r/1000.0}') || temp_c="$raw"
				break
			fi
		fi
	done
	local uptime_s=$(awk '{printf "%.0f", $1}' /proc/uptime 2>/dev/null)
	local clients=0
	[ -f /tmp/dhcp.leases ] && clients=$(wc -l < /tmp/dhcp.leases 2>/dev/null || echo 0)
	local wan_ip=""
	command -v ubus >/dev/null 2>&1 && wan_ip=$(ubus call network.interface.wan status 2>/dev/null | awk -F'"' '/"address":/{print $4; exit}')
	printf '%s|%s|%s|%s|%s|%s' "${cpu_est:-0}" "${ram_pct:-0}" "${temp_c:-0}" "${uptime_s:-0}" "${clients:-0}" "${wan_ip:-N/A}"
}

queue_gsheet_sample() {
	local now_ts="$1" iface="$2" drx="$3" dtx="$4"
	# Only queue when NTP has synced (avoid 2022 build-time timestamps after cold boot)
	[ "$now_ts" -gt 1700000000 ] 2>/dev/null || return 0
	local bid=$(get_boot_id)
	local sid="${bid}_${now_ts}"
	local hw=$(sample_hw_metrics)
	printf '%s|%s|%s|%s|%s|%s\n' "$sid" "$now_ts" "$iface" "$drx" "$dtx" "$hw" >> "$QUEUE_FILE"
	# Cap RAM queue at 576 samples (~48h) to protect 256MB RAM during extended outages
	local qlen=$(wc -l < "$QUEUE_FILE" 2>/dev/null || echo 0)
	if [ "${qlen:-0}" -gt 576 ]; then
		tail -n 576 "$QUEUE_FILE" > "${QUEUE_FILE}.tmp" && mv -f "${QUEUE_FILE}.tmp" "$QUEUE_FILE"
	fi
}

do_push_gsheet() {
	local enabled=$(gsheet_get enabled)
	local url=$(gsheet_get url)
	local secret=$(gsheet_get secret)
	if [ "$enabled" != "1" ] || [ -z "$url" ] || [ -z "$secret" ]; then
		echo '{"ok":false,"err":"Google Sheets sync not configured"}'
		return 1
	fi
	if ! mkdir "$GSHEET_LOCK" 2>/dev/null; then
		echo '{"ok":false,"err":"Sync already running"}'
		return 1
	fi
	trap 'rmdir "$GSHEET_LOCK" 2>/dev/null' EXIT

	if [ ! -s "$QUEUE_FILE" ]; then
		# Enqueue one fresh snapshot if triggered manually
		local now_ts=$(date +%s)
		local iface=$(detect_wan_iface)
		queue_gsheet_sample "$now_ts" "$iface" 0 0
	fi
	if [ ! -s "$QUEUE_FILE" ]; then
		echo '{"ok":false,"err":"No samples queued (check router NTP clock)"}'
		return 1
	fi

	# Take up to 48 queued samples per batch to keep payload small
	local batch_file="/tmp/xmir_gsheet_batch.tsv"
	local payload_file="/tmp/xmir_gsheet_payload.json"
	head -n 48 "$QUEUE_FILE" > "$batch_file"
	local count=$(wc -l < "$batch_file" 2>/dev/null || echo 0)

	# Build JSON payload safely
	local sec_esc=$(printf '%s' "$secret" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')
	printf '{"secret":"%s","samples":[' "$sec_esc" > "$payload_file"
	local first=1
	while IFS='|' read -r sid ts iface drx dtx cpu ram temp up cli wip; do
		[ -z "$sid" ] && continue
		[ "$first" = "0" ] && printf ',' >> "$payload_file"
		printf '{"id":"%s","ts":%s,"iface":"%s","rx":%s,"tx":%s,"cpu":%s,"ram_pct":%s,"temp_c":"%s","uptime":%s,"clients":%s,"wan_ip":"%s"}' \
			"$sid" "${ts:-0}" "$iface" "${drx:-0}" "${dtx:-0}" "${cpu:-0}" "${ram:-0}" "${temp:-0}" "${up:-0}" "${cli:-0}" "${wip:-N/A}" >> "$payload_file"
		first=0
	done < "$batch_file"
	printf ']}' >> "$payload_file"

	# Note: Do NOT use -X POST so curl converts Google Apps Script's 302 redirect to GET cleanly
	local resp=""
	resp=$(curl -fsSL --connect-timeout 8 --max-time 20 -H "Content-Type: application/json" --data-binary @"$payload_file" "$url" 2>/dev/null)
	rm -f "$payload_file" "$batch_file"

	if printf '%s' "$resp" | grep -q '"ok":true'; then
		# Remove sent lines from top of queue
		local total=$(wc -l < "$QUEUE_FILE" 2>/dev/null || echo 0)
		local rem=$((total - count))
		if [ "$rem" -gt 0 ]; then
			tail -n "$rem" "$QUEUE_FILE" > "${QUEUE_FILE}.tmp" && mv -f "${QUEUE_FILE}.tmp" "$QUEUE_FILE"
		else
			: > "$QUEUE_FILE"
		fi
		echo "$(date '+%Y-%m-%d %H:%M:%S') OK (sent $count)" > "$GSHEET_LOG"
		echo "{\"ok\":true,\"sent\":$count}"
		return 0
	else
		echo "$(date '+%Y-%m-%d %H:%M:%S') Failed (kept in RAM queue)" > "$GSHEET_LOG"
		echo '{"ok":false,"err":"Google Sheets rejected or unreachable (kept in RAM queue)"}'
		return 1
	fi
}

do_tick() {
	init_ram_db
	local iface=$(detect_wan_iface)
	local now_ts=$(date +%s)
	local today=$(date +%Y-%m-%d)
	local month=$(date +%Y-%m)

	set -- $(read_iface_bytes "$iface")
	local cur_rx="${1:-0}"
	local cur_tx="${2:-0}"

	local prev_iface="" prev_ts="0" prev_rx="0" prev_tx="0"
	if [ -f "$STATE_FILE" ]; then
		read prev_iface prev_ts prev_rx prev_tx < "$STATE_FILE"
	fi

	echo "$iface $now_ts $cur_rx $cur_tx" > "$STATE_FILE"

	local drx=0 dtx=0
	if [ "$prev_iface" = "$iface" ] && [ "$prev_ts" -gt 0 ] 2>/dev/null; then
		drx=$(awk -v c="$cur_rx" -v p="$prev_rx" 'BEGIN {
			d = c - p;
			if (d < 0) {
				if (p > 2147483648 && c < 2147483648) d = (4294967296 - p) + c;
				else d = c;
			}
			printf "%.0f", d
		}')
		dtx=$(awk -v c="$cur_tx" -v p="$prev_tx" 'BEGIN {
			d = c - p;
			if (d < 0) {
				if (p > 2147483648 && c < 2147483648) d = (4294967296 - p) + c;
				else d = c;
			}
			printf "%.0f", d
		}')
	fi

	awk -F'|' -v today="$today" -v month="$month" -v drx="$drx" -v dtx="$dtx" '
	BEGIN { OFS="|"; found_d=0; found_m=0 }
	$1 == "D" && $2 == today {
		$3 = sprintf("%.0f", $3 + drx);
		$4 = sprintf("%.0f", $4 + dtx);
		found_d = 1;
		print; next
	}
	$1 == "D" && $2 != today { next }
	$1 == "M" && $2 == month {
		$3 = sprintf("%.0f", $3 + drx);
		$4 = sprintf("%.0f", $4 + dtx);
		found_m = 1;
		print; next
	}
	$1 == "M" { print }
	END {
		if (!found_d) printf "D|%s|%.0f|%.0f\n", today, drx, dtx;
		if (!found_m) printf "M|%s|%.0f|%.0f\n", month, drx, dtx;
	}
	' "$RAM_DB" > "${RAM_DB}.tmp" && mv -f "${RAM_DB}.tmp" "$RAM_DB"

	awk -F'|' '$1 == "D" {print}' "$RAM_DB" > "${RAM_DB}.trim"
	awk -F'|' '$1 == "M" {print}' "$RAM_DB" | sort -t'|' -k2,2 | tail -n 12 >> "${RAM_DB}.trim"
	mv -f "${RAM_DB}.trim" "$RAM_DB"

	if [ "$(gsheet_get enabled)" = "1" ]; then
		# Cloud mode: zero NAND writes; queue in RAM & push batch every 6 ticks (30 min)
		queue_gsheet_sample "$now_ts" "$iface" "$drx" "$dtx"
		local gticks=0
		[ -f "$GSHEET_TICK" ] && read gticks < "$GSHEET_TICK"
		gticks=$((gticks + 1))
		if [ "$gticks" -ge 6 ]; then
			do_push_gsheet >/dev/null 2>&1
			gticks=0
		fi
		echo "$gticks" > "$GSHEET_TICK"
	else
		# Local Flash-safe mode: sync to NAND every 72 ticks (~6 hours)
		local ticks=0
		[ -f "$TICK_FILE" ] && read ticks < "$TICK_FILE"
		ticks=$((ticks + 1))
		if [ "$ticks" -ge 72 ]; then
			cp -f "$RAM_DB" "$FLASH_DB" 2>/dev/null
			ticks=0
		fi
		echo "$ticks" > "$TICK_FILE"
	fi
}

do_save() {
	do_tick
	cp -f "$RAM_DB" "$FLASH_DB" 2>/dev/null
	echo "0" > "$TICK_FILE"
}

do_reset() {
	local iface=$(detect_wan_iface)
	local now_ts=$(date +%s)
	set -- $(read_iface_bytes "$iface")
	echo "$iface $now_ts ${1:-0} ${2:-0}" > "$STATE_FILE"
	: > "$RAM_DB"
	: > "$FLASH_DB"
	: > "$QUEUE_FILE"
	echo "0" > "$TICK_FILE"
	do_tick
	[ "$(gsheet_get enabled)" = "1" ] || cp -f "$RAM_DB" "$FLASH_DB" 2>/dev/null
}

do_json() {
	init_ram_db
	local iface=$(detect_wan_iface)
	local today=$(date +%Y-%m-%d)
	local month=$(date +%Y-%m)
	set -- $(read_iface_bytes "$iface")
	local cur_rx="${1:-0}"
	local cur_tx="${2:-0}"
	local now_ts=$(date +%s)

	local today_rx=0 today_tx=0 month_rx=0 month_tx=0
	while IFS='|' read -r typ key rx tx; do
		if [ "$typ" = "D" ] && [ "$key" = "$today" ]; then
			today_rx="$rx"; today_tx="$tx"
		elif [ "$typ" = "M" ] && [ "$key" = "$month" ]; then
			month_rx="$rx"; month_tx="$tx"
		fi
	done < "$RAM_DB"

	printf '{"iface":"%s","ts":%s,"raw_rx":%s,"raw_tx":%s,"today":{"date":"%s","rx":%s,"tx":%s},"month":{"month":"%s","rx":%s,"tx":%s},"history":[' \
		"$iface" "$now_ts" "$cur_rx" "$cur_tx" "$today" "${today_rx:-0}" "${today_tx:-0}" "$month" "${month_rx:-0}" "${month_tx:-0}"

	local first=1
	awk -F'|' '$1 == "M" {print $2 "|" $3 "|" $4}' "$RAM_DB" | sort -r | while IFS='|' read -r m rx tx; do
		[ "$first" = "0" ] && printf ','
		printf '{"month":"%s","rx":%s,"tx":%s}' "$m" "${rx:-0}" "${tx:-0}"
		first=0
	done
	printf ']}'
}

case "$1" in
	tick)        do_tick ;;
	save)        do_save; echo '{"ok":true}' ;;
	reset)       do_reset; echo '{"ok":true}' ;;
	json)        do_json ;;
	push_gsheet) do_push_gsheet ;;
	*)           echo "Usage: $0 {tick|save|reset|json|push_gsheet}" >&2; exit 1 ;;
esac
