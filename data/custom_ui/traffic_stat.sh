#!/bin/sh
# WAN Traffic Monitor for Xiaomi CR8806
# - Samples every 5 minutes in RAM (/tmp/xmir_traffic.db)
# - Cloud Sync mode: ZERO NAND writes (Save/Reset never touch FLASH_DB)
#   * Split-phase locking: snapshot batch under lock -> HTTPS outside lock -> ack-only delete under lock
#   * In-flight batch IDs are never mutated or compacted until server confirms acked_ids/late_ids
#   * Queue compaction compacts ONLY unsent queued samples by UTC quarter-hour when > 576 rows

DATA_DIR="/data/xmir_custom"
FLASH_DB="$DATA_DIR/traffic.db"
GSHEET_CONF="$DATA_DIR/gsheet.conf"
RAM_DB="/tmp/xmir_traffic.db"
STATE_FILE="/tmp/xmir_traffic.state"
TICK_FILE="/tmp/xmir_traffic.ticks"
LAST_TICK_FILE="/tmp/xmir_traffic.last_tick"
QUEUE_FILE="/tmp/xmir_gsheet_queue.tsv"
INFLIGHT_FILE="/tmp/xmir_gsheet_inflight.tsv"
GSHEET_TICK="/tmp/xmir_gsheet.ticks"
GSHEET_LOG="/tmp/xmir_gsheet.log"
Q_LOCK="/tmp/xmir_gsheet_q.lock"
PUSH_LOCK="/tmp/xmir_gsheet_push.lock"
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

is_cloud_enabled() {
	[ "$(gsheet_get enabled)" = "1" ]
}

acquire_q_lock() {
	local i=0
	while [ "$i" -lt 20 ]; do
		mkdir "$Q_LOCK" 2>/dev/null && return 0
		sleep 1
		i=$((i + 1))
	done
	return 1
}

release_q_lock() {
	rmdir "$Q_LOCK" 2>/dev/null || true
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
			# Never fall back to br-lan (would count internal LAN traffic as WAN)
			echo ""
			return 1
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
		if ! is_cloud_enabled && [ -f "$FLASH_DB" ]; then
			cp -f "$FLASH_DB" "$RAM_DB"
		else
			: > "$RAM_DB"
		fi
	fi
}

sample_hw_metrics() {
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

wan_link_speed() {
	local dev info speed wan_port
	# Match the stock ethstatus switch mapping. Dynamic WAN requires a live map.
	[ "$(uci -q get network.dyn_wan.enable)" != 1 ] || return 0
	wan_port=$(uci -q get misc.sw_reg.sw_wan_port)
	case "$wan_port" in
		1|2|3|4)
			if info=$(timeout -t 3 swconfig dev switch1 port "$wan_port" get link 2>/dev/null); then
				case "$info" in
					*link:down*) printf 'down'; return ;;
					*link:up*)
						speed=$(printf '%s\n' "$info" | sed -n 's/.*speed:\([1-9][0-9]*\)base[^ ]*.*/\1/p')
						if [ -n "$speed" ]; then printf '%s' "$speed"; return; fi
						;;
				esac
			fi
			;;
	esac
	# Ethernet WAN can still be queried beneath PPPoE if switch data is unavailable.
	dev=$(uci -q get network.wan.ifname)
	case "$dev" in eth[0-9]*) ;; *) return 0 ;; esac
	case "$dev" in *[!A-Za-z0-9]*) return 0 ;; esac
	info=$(timeout -t 3 ethtool "$dev" 2>/dev/null) || return 0
	case "$info" in
		*"Link detected: no"*) printf 'down'; return ;;
		*"Link detected: yes"*) ;;
		*) return ;;
	esac
	speed=$(printf '%s\n' "$info" | awk '/^[[:space:]]*Speed:[[:space:]]*[0-9]+Mb\/s[[:space:]]*$/ { gsub(/[^0-9]/, ""); print; exit }')
	case "$speed" in ''|0|*[!0-9]*) ;; *) printf '%s' "$speed" ;; esac
}

sample_ping_ms() {
	local target result
	for target in 1.1.1.1 94.140.14.14; do
		result=$(timeout -t 3 ping -c 1 -W 2 "$target" 2>/dev/null) || continue
		result=$(printf '%s\n' "$result" | awk 'match($0,/time[=<][0-9]+(\.[0-9]+)?/) { print substr($0,RSTART+5,RLENGTH-5); exit }')
		[ -n "$result" ] || continue
		printf '%s' "$result"
		return
	done
}

sample_clients_band() {
	local lan radios neighbours fdb wired
	lan=$(ubus call network.interface.lan status 2>/dev/null | awk -F'"' '/"l3_device":/{print $4; exit}')
	case "$lan" in ''|-*|*[!A-Za-z0-9_.-]*) return 0 ;; esac
	radios=$(timeout -t 3 iwinfo 2>/dev/null)
	neighbours=$(ip neigh show dev "$lan" 2>/dev/null)
	fdb=$(brctl showmacs "$lan" 2>/dev/null)
	wired=$(uci -q get network.lan.ifname)
	[ -n "$radios$neighbours$fdb" ] || return 0
	{
		printf '%s\n' "$radios" | awk '
			/^[^[:space:]]+[[:space:]]+ESSID:/ { dev=$1 }
			dev != "" && match($0,/\([25]\.[0-9]+ GHz\)/) {
				print dev, substr($0,RSTART+1,1); dev=""
			}
		' | while read -r radio band; do
			case "$radio" in ''|-*|*[!A-Za-z0-9_.-]*) continue ;; esac
			timeout -t 3 iwinfo "$radio" assoclist 2>/dev/null | awk -v b="$band" 'NF && length($1)==17 { print "wifi", b, $1 }'
		done
		for dev in $wired; do
			case "$dev" in eth[0-9]*) ;; *) continue ;; esac
			case "$dev" in *[!A-Za-z0-9_.-]*) continue ;; esac
			local port=""
			read -r port 2>/dev/null < "/sys/class/net/$lan/brif/$dev/port_no" || continue
			case "$port" in 0x*) ;; *) continue ;; esac
			case "$port" in 0x|*[!0-9a-fA-Fx]*) continue ;; esac
			printf 'wired %s\n' "$((port))"
		done
		printf '%s\n' "$fdb" | awk 'NF && $1 ~ /^[0-9]+$/ && $3=="no" {print "fdb", $1, $2}'
		printf '%s\n' "$neighbours" | awk '$NF ~ /^(REACHABLE|DELAY|PROBE|STALE)$/ {
			for(i=1;i<NF;i++) if($i=="lladdr") print "seen", $(i+1), $NF
		}'
	} | awk '
		function mac(s) {
			return length(s)==17 && s ~ /^[0-9A-Fa-f:]+$/ && s != "00:00:00:00:00:00"
		}
		$1=="wifi" && mac($3) {
			m=tolower($3); seen[m]=1
			if ($2==2) band2[m]=1
			if ($2==5) band5[m]=1
		}
		$1=="wired" { port[$2]=1 }
		$1=="fdb" && mac($3) {
			m=tolower($3); learned[m]=1
			if (port[$2]) wired[m]=1
		}
		$1=="seen" && mac($2) {
			m=tolower($2)
			if ($3 != "STALE" || learned[m]) seen[m]=1
		}
		END {
			for (m in seen) {
				if ((band2[m] && band5[m]) || ((band2[m] || band5[m]) && wired[m])) unknown++
				else if (band2[m]) two++
				else if (band5[m]) five++
				else if (wired[m]) lan++
				else unknown++
			}
			printf "%d/%d/%d/%d", two, five, lan, unknown
		}'
}

# Row format (18 fields):
#   1:sid | 2:boot_id | 3:day | 4:ts | 5:rx | 6:tx | 7:cpu | 8:ram | 9:temp | 10:uptime | 11:clients | 12:wan_ip | 13:iface | 14:compacted | 15:gen | 16:wan_speed | 17:ping_ms | 18:clients_band
COLLECTOR_GEN=3

epoch_to_day() {
	local ts="$1" out=""
	out=$(date -d "@$ts" +%Y-%m-%d 2>/dev/null) ||
	out=$(date -D %s -d "$ts" +%Y-%m-%d 2>/dev/null) ||
	out=$(lua -e "print(os.date('%Y-%m-%d', tonumber(arg[1])))" "$ts" 2>/dev/null) || return 1
	case "$out" in
		[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) printf '%s\n' "$out" ;;
		*) return 1 ;;
	esac
}

# Normalize older on-disk queue layouts under the queue lock. Preserve the
# original file on malformed rows or conversion errors.
normalize_queue_locked() {
	local file="$1"
	[ -s "$file" ] || return 0
	if awk -F'|' 'NF != 18 { exit 1 }' "$file"; then
		return 0
	fi
	if (
		while IFS= read -r row || [ -n "$row" ]; do
			IFS='|' read -r id f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 extra <<EOF
$row
EOF
			case "$(printf '%s\n' "$row" | awk -F'|' '{print NF}')" in
				11)
					case "$f2" in ''|*[!0-9]*) exit 1 ;; esac
					day=$(epoch_to_day "$f2") || exit 1
					printf '%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|0|0|||\n' \
						"$id" "${id%%_*}" "$day" "$f2" "$f4" "$f5" "$f6" "$f7" "$f8" "$f9" "$f10" "$f11" "$f3" || exit 1
					;;
				13)
					# A previous compactor omitted iface and put its flag in column 13.
					case "$id:$f13" in cmp_*:1) ;; *) exit 1 ;; esac
					printf '%s||1|0|||\n' "${row%|*}" || exit 1
					;;
				14) printf '%s|0|||\n' "$row" || exit 1 ;;
				15) printf '%s|||\n' "$row" || exit 1 ;;
				18) printf '%s\n' "$row" || exit 1 ;;
				*) exit 1 ;;
			esac
		done < "$file"
	) > "${file}.normalized" && mv -f "${file}.normalized" "$file"; then
		return 0
	fi
	rm -f "${file}.normalized"
	printf '%s\n' 'Cannot normalize legacy traffic queue; original retained' > "$GSHEET_LOG"
	return 1
}

# Compact only unsent rows by UTC quarter-hour and collector generation.
compact_queue_locked() {
	[ -f "$QUEUE_FILE" ] || return 0
	local qlen
	qlen=$(wc -l < "$QUEUE_FILE") || return 1
	[ "$qlen" -gt 576 ] || return 0
	normalize_queue_locked "$QUEUE_FILE" || return 1

	local keep=480 excess=$((qlen - 480)) result=0
	if ! (
		head -n "$excess" "$QUEUE_FILE" > "${QUEUE_FILE}.old" &&
		tail -n "$keep" "$QUEUE_FILE" > "${QUEUE_FILE}.new" || exit 1

		awk -F'|' '
		NF != 18 || $4 !~ /^[0-9]+$/ { bad=1; exit }
		{
			g = $15 == "" ? 0 : $15
			bucket = int($4 / 900)
			k = bucket SUBSEP g
			rx[k] += $5
			tx[k] += $6
			if (!(k in ts) || $4+0 >= ts[k]) {
				ts[k] = $4+0
				boot[k] = $2
				day[k] = $3
				hw[k] = $7 "|" $8 "|" $9 "|" $10 "|" $11 "|" $12
				iface[k] = $13
				gen[k] = g
			}
		}
		END {
			if (bad) exit 1
			for (k in ts)
				printf "cmp_q15_%.0f_g%s_%.0f|%s|%s|%.0f|%.0f|%.0f|%s|%s|1|%s|||\n", int(ts[k]/900), gen[k], ts[k], boot[k], day[k], ts[k], rx[k], tx[k], hw[k], iface[k], gen[k]
		}' "${QUEUE_FILE}.old" > "${QUEUE_FILE}.compact" || exit 1

		LC_ALL=C sort -t'|' -k4,4n "${QUEUE_FILE}.compact" "${QUEUE_FILE}.new" > "${QUEUE_FILE}.sorted" || exit 1
		local remaining dropped warning
		remaining=$(wc -l < "${QUEUE_FILE}.sorted") || exit 1
		dropped=$((remaining - 576))
		if [ "$dropped" -gt 0 ]; then
			warning=$(awk -F'|' -v n="$dropped" 'NR<=n {rx+=$5; tx+=$6} END {
				printf "Dropped %d unsent queue rows (including rollups): DOWN %.0f bytes, UP %.0f bytes", n, rx, tx
			}' "${QUEUE_FILE}.sorted") || exit 1
			tail -n 576 "${QUEUE_FILE}.sorted" > "${QUEUE_FILE}.tmp" &&
				mv -f "${QUEUE_FILE}.tmp" "$QUEUE_FILE" || exit 1
			printf '%s\n' "$warning" > "${GSHEET_LOG}.dropped"
			logger -t xmir-traffic "$warning"
		else
			mv -f "${QUEUE_FILE}.sorted" "$QUEUE_FILE" || exit 1
		fi
	); then result=1; fi
	rm -f "${QUEUE_FILE}.old" "${QUEUE_FILE}.new" "${QUEUE_FILE}.compact" "${QUEUE_FILE}.sorted" "${QUEUE_FILE}.tmp"
	return "$result"
}

queue_gsheet_sample() {
	local now_ts="$1" day="$2" iface="$3" drx="$4" dtx="$5"
	[ "$now_ts" -gt 1700000000 ] 2>/dev/null || return 0
	local bid=$(get_boot_id)
	local sid="${bid}_${now_ts}"
	local hw=$(sample_hw_metrics)
	local speed=$(wan_link_speed)
	local ping_ms=$(sample_ping_ms)
	local clients_band=$(sample_clients_band)
	acquire_q_lock || return 1
	printf '%s|%s|%s|%s|%s|%s|%s|%s|0|%s|%s|%s|%s\n' "$sid" "$bid" "$day" "$now_ts" "$drx" "$dtx" "$hw" "$iface" "$COLLECTOR_GEN" "$speed" "$ping_ms" "$clients_band" >> "$QUEUE_FILE"
	compact_queue_locked
	release_q_lock
}

do_push_gsheet() {
	local enabled=$(gsheet_get enabled)
	local url=$(gsheet_get url)
	local secret=$(gsheet_get secret)
	if [ "$enabled" != "1" ] || [ -z "$url" ] || [ -z "$secret" ]; then
		echo '{"ok":false,"err":"Google Sheets sync not configured"}'
		return 1
	fi
	if ! mkdir "$PUSH_LOCK" 2>/dev/null; then
		echo '{"ok":false,"err":"Sync already running"}'
		return 1
	fi
	trap 'rmdir "$PUSH_LOCK" 2>/dev/null' EXIT

	# Phase 1 (under queue lock): normalize legacy layouts without changing IDs,
	# then reuse the in-flight batch or take up to 48 queued rows.
	acquire_q_lock || { echo '{"ok":false,"err":"Queue lock busy"}'; return 1; }
	if ! normalize_queue_locked "$INFLIGHT_FILE"; then
		release_q_lock
		echo '{"ok":false,"err":"Cannot normalize legacy traffic queue; original retained"}'
		return 1
	fi
	if [ ! -s "$INFLIGHT_FILE" ]; then
		if [ ! -s "$QUEUE_FILE" ]; then
			release_q_lock
			local now_ts=$(date +%s)
			local day=$(date +%Y-%m-%d)
			local iface=$(detect_wan_iface)
			if [ -n "$iface" ]; then
				queue_gsheet_sample "$now_ts" "$day" "$iface" 0 0
			fi
			acquire_q_lock || { echo '{"ok":false,"err":"Queue lock busy"}'; return 1; }
		fi
		if ! normalize_queue_locked "$QUEUE_FILE"; then
			release_q_lock
			echo '{"ok":false,"err":"Cannot normalize legacy traffic queue; original retained"}'
			return 1
		fi
		if [ -s "$QUEUE_FILE" ]; then
			head -n 48 "$QUEUE_FILE" > "$INFLIGHT_FILE"
			local total=$(wc -l < "$QUEUE_FILE" 2>/dev/null || echo 0)
			local taken=$(wc -l < "$INFLIGHT_FILE" 2>/dev/null || echo 0)
			local rem=$((total - taken))
			if [ "$rem" -gt 0 ]; then
				tail -n "$rem" "$QUEUE_FILE" > "${QUEUE_FILE}.tmp" && mv -f "${QUEUE_FILE}.tmp" "$QUEUE_FILE"
			else
				: > "$QUEUE_FILE"
			fi
		fi
	fi
	release_q_lock

	if [ ! -s "$INFLIGHT_FILE" ]; then
		echo '{"ok":false,"err":"No samples queued (check WAN or NTP clock)"}'
		return 1
	fi

	# Phase 2 (outside queue lock): build JSON payload from INFLIGHT_FILE preserving original gen (legacy rows without col 15 get gen=0)
	local payload_file="/tmp/xmir_gsheet_payload.json"
	local sec_esc=$(printf '%s' "$secret" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')
	printf '{"secret":"%s","samples":[' "$sec_esc" > "$payload_file"
	local first=1
	while IFS='|' read -r sid bid day ts drx dtx cpu ram temp up cli wip iface cmp gen wan_speed ping_ms clients_band; do
		[ -z "$sid" ] && continue
		[ "$first" = "0" ] && printf ',' >> "$payload_file"
		printf '{"id":"%s","boot_id":"%s","ts":%s,"iface":"%s","rx":%s,"tx":%s,"cpu":%s,"ram_pct":%s,"temp_c":"%s","uptime":%s,"clients":%s,"wan_ip":"%s","compacted":%s,"gen":%s,"wan_speed":"%s","ping_ms":"%s","clients_band":"%s"}' \
			"$sid" "$bid" "${ts:-0}" "$iface" "${drx:-0}" "${dtx:-0}" "${cpu:-0}" "${ram:-0}" "${temp:-0}" "${up:-0}" "${cli:-0}" "${wip:-N/A}" "${cmp:-0}" "${gen:-0}" "$wan_speed" "$ping_ms" "$clients_band" >> "$payload_file"
		first=0
	done < "$INFLIGHT_FILE"
	printf ']}' >> "$payload_file"

	local resp=""
	resp=$(curl -fsSL --connect-timeout 8 --max-time 25 -H "Content-Type: application/json" --data-binary @"$payload_file" "$url" 2>/dev/null)
	rm -f "$payload_file"

	# Phase 3 (under queue lock): remove ONLY IDs explicitly confirmed in acked_ids, late_ids, or unverified_ids
	if printf '%s' "$resp" | grep -q '"ok":true'; then
		local ack_file="/tmp/xmir_gsheet_acked.ids"
		local late_file="/tmp/xmir_gsheet_late.ids"
		local unv_file="/tmp/xmir_gsheet_unv.ids"
		printf '%s' "$resp" | sed -n 's/.*"acked_ids":\[\([^]]*\)\].*/\1/p' | tr ',' '\n' | tr -d '" ' | grep -v '^$' > "$ack_file"
		printf '%s' "$resp" | sed -n 's/.*"late_ids":\[\([^]]*\)\].*/\1/p' | tr ',' '\n' | tr -d '" ' | grep -v '^$' > "$late_file"
		printf '%s' "$resp" | sed -n 's/.*"unverified_ids":\[\([^]]*\)\].*/\1/p' | tr ',' '\n' | tr -d '" ' | grep -v '^$' > "$unv_file"
		local ack_cnt=$(wc -l < "$ack_file" 2>/dev/null || echo 0)
		local late_cnt=$(wc -l < "$late_file" 2>/dev/null || echo 0)
		local unv_cnt=$(wc -l < "$unv_file" 2>/dev/null || echo 0)

		cat "$ack_file" "$late_file" "$unv_file" > "${ack_file}.all"
		acquire_q_lock || { rm -f "$ack_file" "$late_file" "$unv_file" "${ack_file}.all"; echo '{"ok":false,"err":"Queue lock busy"}'; return 1; }
		if [ -s "${ack_file}.all" ]; then
			awk -F'|' 'NR==FNR{seen[$1]=1; next} !($1 in seen){print}' "${ack_file}.all" "$INFLIGHT_FILE" > "${INFLIGHT_FILE}.tmp" &&
				mv -f "${INFLIGHT_FILE}.tmp" "$INFLIGHT_FILE"
		fi
		release_q_lock
		rm -f "$ack_file" "$late_file" "$unv_file" "${ack_file}.all"

		echo "$(date '+%Y-%m-%d %H:%M:%S') OK (acked $ack_cnt, late $late_cnt, unverified $unv_cnt)" > "$GSHEET_LOG"
		printf '{"ok":true,"sent":%s,"late":%s,"unverified":%s}\n' "${ack_cnt:-0}" "${late_cnt:-0}" "${unv_cnt:-0}"
		return 0
	else
		echo "$(date '+%Y-%m-%d %H:%M:%S') Failed (in-flight batch preserved for retry)" > "$GSHEET_LOG"
		echo '{"ok":false,"err":"Google Sheets unreachable or rejected (batch preserved for retry)"}'
		return 1
	fi
}

do_clear_queue() {
	acquire_q_lock || { echo '{"ok":false,"err":"Queue lock busy"}'; return 1; }
	: > "$QUEUE_FILE"
	: > "$INFLIGHT_FILE"
	release_q_lock
	echo "$(date '+%Y-%m-%d %H:%M:%S') RAM queue cleared manually" > "$GSHEET_LOG"
	echo '{"ok":true}'
}

do_tick() {
	init_ram_db
	local iface=$(detect_wan_iface)
	if [ -z "$iface" ]; then
		return 0
	fi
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
	printf '%s\n' "$now_ts" > "${LAST_TICK_FILE}.tmp.$$" && mv -f "${LAST_TICK_FILE}.tmp.$$" "$LAST_TICK_FILE"

	if is_cloud_enabled; then
		# Cloud mode: ZERO NAND writes; queue in RAM & push batch every 6 ticks (30 min)
		queue_gsheet_sample "$now_ts" "$today" "$iface" "$drx" "$dtx"
		local gticks=0
		[ -f "$GSHEET_TICK" ] && read gticks < "$GSHEET_TICK"
		gticks=$((gticks + 1))
		if [ "$gticks" -ge 6 ]; then
			do_push_gsheet >/dev/null 2>&1
			gticks=0
		fi
		echo "$gticks" > "$GSHEET_TICK"
	else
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
	if is_cloud_enabled; then
		echo '{"ok":false,"err":"Flash save disabled in Cloud Sync mode (use Push Now)"}'
		return 1
	fi
	do_tick
	cp -f "$RAM_DB" "$FLASH_DB" 2>/dev/null
	echo "0" > "$TICK_FILE"
	echo '{"ok":true}'
}

do_reset() {
	local iface=$(detect_wan_iface)
	local now_ts=$(date +%s)
	if [ -n "$iface" ]; then
		set -- $(read_iface_bytes "$iface")
		echo "$iface $now_ts ${1:-0} ${2:-0}" > "$STATE_FILE"
	else
		rm -f "$STATE_FILE"
	fi
	: > "$RAM_DB"
	echo "0" > "$TICK_FILE"
	if ! is_cloud_enabled; then
		: > "$FLASH_DB"
	fi
	echo '{"ok":true}'
}

do_json() {
	init_ram_db
	local iface=$(detect_wan_iface)
	local today=$(date +%Y-%m-%d)
	local month=$(date +%Y-%m)
	local cur_rx=0 cur_tx=0
	if [ -n "$iface" ]; then
		set -- $(read_iface_bytes "$iface")
		cur_rx="${1:-0}"
		cur_tx="${2:-0}"
	fi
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
		"${iface:-N/A}" "$now_ts" "$cur_rx" "$cur_tx" "$today" "${today_rx:-0}" "${today_tx:-0}" "$month" "${month_rx:-0}" "${month_tx:-0}"

	local first=1
	awk -F'|' '$1 == "M" {print $2 "|" $3 "|" $4}' "$RAM_DB" | sort -r | while IFS='|' read -r m rx tx; do
		[ "$first" = "0" ] && printf ','
		printf '{"month":"%s","rx":%s,"tx":%s}' "$m" "${rx:-0}" "${tx:-0}"
		first=0
	done
	printf ']}'
}

case "$1" in
	tick)
		pause_helper=/etc/crontabs/patches/custom_ui/pause_firewall.sh
		if [ -x "$pause_helper" ] &&
		   { [ -e /tmp/xmir-device-pause.pending ] || [ -e /tmp/xmir-device-pause.applying ]; }; then
			"$pause_helper" retry >/dev/null 2>&1
		fi
		do_tick
		;;
	save)        do_save ;;
	reset)       do_reset ;;
	clear_queue) do_clear_queue ;;
	json)        do_json ;;
	push_gsheet) do_push_gsheet ;;
	*)           echo "Usage: $0 {tick|save|reset|clear_queue|json|push_gsheet}" >&2; exit 1 ;;
esac
