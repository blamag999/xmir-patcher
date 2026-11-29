#!/bin/sh
# WAN Traffic Monitor for Xiaomi CR8806 (Flash-safe: RAM state + 6h Flash sync)

DATA_DIR="/data/xmir_custom"
FLASH_DB="$DATA_DIR/traffic.db"
RAM_DB="/tmp/xmir_traffic.db"
STATE_FILE="/tmp/xmir_traffic.state"
TICK_FILE="/tmp/xmir_traffic.ticks"

mkdir -p "$DATA_DIR" 2>/dev/null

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

	# Save current sample immediately
	echo "$iface $now_ts $cur_rx $cur_tx" > "$STATE_FILE"

	# Calculate delta safely (handle reboot, interface change, and 32-bit wrap-around)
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

	# Update RAM_DB (format: D|YYYY-MM-DD|rx|tx  and  M|YYYY-MM|rx|tx)
	awk -F'|' -v today="$today" -v month="$month" -v drx="$drx" -v dtx="$dtx" '
	BEGIN { OFS="|"; found_d=0; found_m=0 }
	$1 == "D" && $2 == today {
		$3 = sprintf("%.0f", $3 + drx);
		$4 = sprintf("%.0f", $4 + dtx);
		found_d = 1;
		print; next
	}
	$1 == "D" && $2 != today {
		# Keep only today for daily row to keep DB tiny
		next
	}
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

	# Keep at most 12 monthly rows
	awk -F'|' '$1 == "D" {print}' "$RAM_DB" > "${RAM_DB}.trim"
	awk -F'|' '$1 == "M" {print}' "$RAM_DB" | sort -t'|' -k2,2 | tail -n 12 >> "${RAM_DB}.trim"
	mv -f "${RAM_DB}.trim" "$RAM_DB"

	# Sync to Flash every 72 ticks (~6 hours when cron runs every 5 min)
	local ticks=0
	[ -f "$TICK_FILE" ] && read ticks < "$TICK_FILE"
	ticks=$((ticks + 1))
	if [ "$ticks" -ge 72 ]; then
		cp -f "$RAM_DB" "$FLASH_DB" 2>/dev/null
		ticks=0
	fi
	echo "$ticks" > "$TICK_FILE"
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
	echo "0" > "$TICK_FILE"
	do_tick
	cp -f "$RAM_DB" "$FLASH_DB" 2>/dev/null
}

do_json() {
	do_tick
	local iface=$(detect_wan_iface)
	local today=$(date +%Y-%m-%d)
	local month=$(date +%Y-%m)

	# Measure live speed over 1 second? Too slow for UI poll; instead read instantaneous /proc/net/dev
	# and let the browser compute live speed delta cleanly from cur_rx / cur_tx + timestamp!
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
	tick)  do_tick ;;
	save)  do_save; echo '{"ok":true}' ;;
	reset) do_reset; echo '{"ok":true}' ;;
	json)  do_json ;;
	*)     echo "Usage: $0 {tick|save|reset|json}" >&2; exit 1 ;;
esac
