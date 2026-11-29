#!/bin/sh
# fw3 include and CLI for the CR8806 per-device WAN policy.
DATA_DIR=/data/xmir_custom
PAUSED_FILE="$DATA_DIR/paused_macs.conf"
LOCK=/tmp/xmir-device-pause.flock
STATUS_CACHE=/tmp/xmir-device-pause.status
PENDING=/tmp/xmir-device-pause.pending
APPLYING=/tmp/xmir-device-pause.applying
VERIFIED=/tmp/xmir-device-pause.verified
CHAIN=XMIR_DEV_PAUSE
INCLUDE=firewall.xmir_device_pause
INCLUDE_PATH=/etc/crontabs/patches/custom_ui/pause_firewall.sh

valid_mac() {
	printf '%s\n' "$1" | grep -Eq '^([0-9A-F]{2}:){5}[0-9A-F]{2}$'
}

router_mode() {
	case "$(uci -q get xiaoqiang.common.NETMODE)" in
		''|controller|router|whc_cap) ;;
		*) return 1 ;;
	esac
	[ "$(uci -q get misc.hardware.model)" = CR8806 ]
}

choose_wait() {
	local family="$1"
	if "$family" -w 2 -S FORWARD >/dev/null 2>&1; then printf 'seconds'
	elif timeout -t 3 "$family" -w -S FORWARD >/dev/null 2>&1; then printf 'flag'
	elif "$family" -S FORWARD >/dev/null 2>&1; then printf 'none'
	else return 1
	fi
}

firewall() {
	local family="$1" wait
	shift
	case "$family" in
		iptables) wait="$wait4" ;;
		ip6tables) wait="$wait6" ;;
		*) return 1 ;;
	esac
	case "$wait" in
		seconds) "$family" -w 2 "$@" ;;
		flag) timeout -t 3 "$family" -w "$@" ;;
		none) "$family" "$@" ;;
		*) return 1 ;;
	esac
}

fw3_rules() {
	local rules
	rules=$("$@" 2>/dev/null) || return 1
	printf '%s\n' "$rules" | sed 's/ -m comment --comment "!fw3[^"]*" / /g; s/ -m comment --comment !fw3 / /g'
}

# Only interfaces in the live fw3 LAN forwarding and WAN destination chains
# are eligible. Reject unrecognized rule layouts instead of guessing devices.
zone_devices() {
	local family="$1" kind="$2" rules
	case "$kind" in
		lan)
			rules=$(fw3_rules firewall "$family" -S FORWARD) || return 1
			printf '%s\n' "$rules" | awk '
				NF==6 && $1=="-A" && $2=="FORWARD" && $3=="-i" &&
				$4 ~ /^[A-Za-z0-9_.:-]+[+]?$/ && $4 !~ /^-/ && $5=="-j" && $6=="zone_lan_forward" {print $4}' | sort -u
			;;
		wan)
			rules=$(fw3_rules firewall "$family" -S zone_wan_dest_ACCEPT) || return 1
			printf '%s\n' "$rules" | awk '
				NF==6 && $1=="-A" && $2=="zone_wan_dest_ACCEPT" && $3=="-o" &&
				$4 ~ /^[A-Za-z0-9_.:-]+[+]?$/ && $4 !~ /^-/ && $5=="-j" && $6=="ACCEPT" {print $4}' | sort -u
			;;
	esac
}

get_topology() {
	local family="$1" rules
	rules=$(fw3_rules firewall "$family" -S zone_lan_forward) || return 1
	printf '%s\n' "$rules" | grep -Fxq -- '-A zone_lan_forward -j zone_wan_dest_ACCEPT' || return 1
	lan_devices=$(zone_devices "$family" lan) || return 1
	wan_devices=$(zone_devices "$family" wan) || return 1
	[ -n "$lan_devices" ] && [ -n "$wan_devices" ]
}

# Remove only our own insertion points and chain. No broad rule or flow flush.
clear_family() {
	local family="$1" rules jumps in_dev out_dev tables
	rules=$(firewall "$family" -S FORWARD 2>/dev/null) || return 1
	jumps=$(printf '%s\n' "$rules" | awk -v chain="$CHAIN" '
		NF==8 && $1=="-A" && $2=="FORWARD" && $3=="-i" && $5=="-o" && $7=="-j" && $8==chain &&
		$4 ~ /^[A-Za-z0-9_.:-]+[+]?$/ && $6 ~ /^[A-Za-z0-9_.:-]+[+]?$/ && $4 !~ /^-/ && $6 !~ /^-/ { print $4, $6 }')
	if [ -n "$jumps" ]; then
		while read -r in_dev out_dev; do
			firewall "$family" -D FORWARD -i "$in_dev" -o "$out_dev" -j "$CHAIN" || return 1
		done <<JUMPS
$jumps
JUMPS
	fi
	tables=$(firewall "$family" -S 2>/dev/null) || return 1
	if printf '%s\n' "$tables" | grep -Fxq -- "-N $CHAIN"; then
		firewall "$family" -F "$CHAIN" && firewall "$family" -X "$CHAIN" || return 1
	fi
}

clear_policy() {
	local result=0
	clear_family iptables || result=1
	clear_family ip6tables || result=1
	return "$result"
}

apply_family() {
	local family="$1" policy="$2" lan_devices wan_devices in_dev out_dev mac count=0 rules prefix
	get_topology "$family" || return 1
	firewall "$family" -N "$CHAIN" || return 1
	while IFS= read -r mac; do
		[ -n "$mac" ] || continue
		valid_mac "$mac" || return 1
		firewall "$family" -A "$CHAIN" -m mac --mac-source "$mac" -j REJECT || return 1
		firewall "$family" -C "$CHAIN" -m mac --mac-source "$mac" -j REJECT || return 1
	done < "$policy"
	for in_dev in $lan_devices; do
		for out_dev in $wan_devices; do
			[ "$in_dev" != "$out_dev" ] || return 1
			firewall "$family" -I FORWARD 1 -i "$in_dev" -o "$out_dev" -j "$CHAIN" || return 1
			count=$((count + 1))
		done
	done

	rules=$(firewall "$family" -S FORWARD) || return 1
	prefix=$(printf '%s\n' "$rules" | awk -v n="$count" '$1=="-A" && ++k<=n')
	for in_dev in $lan_devices; do
		for out_dev in $wan_devices; do
			printf '%s\n' "$prefix" | grep -Fxq -- "-A FORWARD -i $in_dev -o $out_dev -j $CHAIN" || return 1
		done
	done
}

apply_policy() {
	local policy="$1"
	clear_policy || return 1
	[ -s "$policy" ] || return 0
	router_mode && apply_family iptables "$policy" && apply_family ip6tables "$policy"
}

register_include() {
	local changes
	if [ "$(uci -q get "$INCLUDE.path")" = "$INCLUDE_PATH" ]; then
		[ "$(uci -q get "$INCLUDE.enabled")" = 1 ] && [ "$(uci -q get "$INCLUDE.reload")" = 1 ]
		return $?
	fi
	changes=$(uci changes firewall) || return 1
	[ -z "$changes" ] && ! uci -q get "$INCLUDE" >/dev/null || return 1
	if uci set "$INCLUDE=include" &&
	   uci set "$INCLUDE.type=script" &&
	   uci set "$INCLUDE.path=$INCLUDE_PATH" &&
	   uci set "$INCLUDE.enabled=1" &&
	   uci set "$INCLUDE.family=any" &&
	   uci set "$INCLUDE.reload=1" &&
	   uci commit firewall; then
		return 0
	fi
	uci -q revert "$INCLUDE"
	return 1
}

unregister_include() {
	local changes
	uci -q get "$INCLUDE" >/dev/null || return 0
	[ "$(uci -q get "$INCLUDE.path")" = "$INCLUDE_PATH" ] || return 1
	changes=$(uci changes firewall) || return 1
	[ -z "$changes" ] || return 1
	if uci delete "$INCLUDE" && uci commit firewall; then return 0; fi
	uci -q revert "$INCLUDE"
	return 1
}

error() {
	printf '{"ok":false,"err":"%s"}\n' "$1"
	return 1
}

save_policy() {
	local pending="$1"
	{ [ ! -s "$pending" ] && [ ! -f "$PAUSED_FILE" ]; } ||
	{ [ -f "$PAUSED_FILE" ] && cmp -s "$pending" "$PAUSED_FILE"; } ||
	{ mkdir -p "$DATA_DIR" && cp "$pending" "$PAUSED_FILE.tmp" && mv -f "$PAUSED_FILE.tmp" "$PAUSED_FILE"; }
}

mark_verified() {
	if [ -s "$PAUSED_FILE" ]; then
		: > "$VERIFIED"
	else
		rm -f "$VERIFIED"
	fi
}

needs_reapply() {
	[ -e "$PENDING" ] || [ -e "$APPLYING" ]
}

reapply_policy() {
	# A new reload can still set PENDING while we hold the lock. Keep that
	# request, and retain APPLYING if this process stops or fails.
	if [ -e "$PENDING" ]; then mv -f "$PENDING" "$APPLYING" || return 1; fi
	[ -e "$APPLYING" ] || return 0
	rm -f "$VERIFIED"
	if [ ! -s "$PAUSED_FILE" ]; then
		rm -f "$APPLYING"
		return
	fi
	if apply_policy "$PAUSED_FILE"; then
		mark_verified && rm -f "$APPLYING"
	else
		clear_policy
		logger -t xmir-pause 'Unable to reapply device pause; retry pending'
		return 1
	fi
}

update_policy() {
	local mode="$1" mac="$2" administrator="$3"
	valid_mac "$mac" || { error 'Invalid device MAC'; return 1; }
	if [ "$mode" = pause ]; then
		if ! router_mode || ! valid_mac "$administrator" || [ "$mac" = "$administrator" ]; then
			error 'Pause is unavailable for this device or management session'
			return 1
		fi
		# Validate both families before changing the current policy.
		if ! get_topology iptables || ! get_topology ip6tables; then
			error 'Cannot verify IPv4 and IPv6 LAN-to-WAN forwarding'
			return 1
		fi
	fi
	local pending="$work/pending"
	if [ -f "$PAUSED_FILE" ]; then
		awk -v mac="$mac" 'NF && $0 != mac' "$PAUSED_FILE" > "$pending" || { error 'Cannot read or stage saved pause rules'; return 1; }
	else
		: > "$pending" || { error 'Cannot stage pause rules'; return 1; }
	fi
	if [ "$mode" = pause ]; then printf '%s\n' "$mac" >> "$pending" || { error 'Cannot stage device MAC'; return 1; }; fi
	sort -u "$pending" > "$work/sorted" || { error 'Cannot sort pending pause rules'; return 1; }
	pending="$work/sorted"

	if [ "$mode" = resume ] && [ -s "$pending" ] &&
	   { ! router_mode || ! get_topology iptables || ! get_topology ip6tables; }; then
		: > "$PENDING" || { error 'Cannot queue remaining pauses for reapply'; return 1; }
		rm -f "$VERIFIED"
		if clear_policy > "$work/apply.log" 2>&1 && save_policy "$pending"; then
			printf '{"ok":true,"msg":"Device resumed. Other saved pauses will reapply when IPv4 and IPv6 forwarding return."}\n'
			return 0
		fi
		rm -f "$PAUSED_FILE.tmp"
		error 'Could not clear runtime rules or save the resume change'
		return 1
	fi

	: > "$APPLYING" || { error 'Cannot record pause transaction'; return 1; }
	rm -f "$VERIFIED"
	if apply_policy "$pending" > "$work/apply.log" 2>&1 &&
	   { [ ! -s "$pending" ] || register_include > "$work/apply.log" 2>&1; }; then
		if save_policy "$pending"; then
			mark_verified && rm -f "$APPLYING"
			printf '{"ok":true}\n'
			return 0
		fi
	fi
	rm -f "$PAUSED_FILE.tmp"
	if apply_policy "$PAUSED_FILE" > "$work/restore.log" 2>&1; then
		mark_verified && rm -f "$APPLYING"
		error 'Pause change failed; previous policy restored'
	else
		: > "$PENDING"
		if clear_policy > "$work/restore.log" 2>&1; then
			error 'Pause change and rollback failed; runtime rules cleared, saved policy retained'
		else
			error 'Pause change and rollback failed; check firewall locally'
		fi
	fi
}

pause_status() {
	local now stamp cached result
	router_mode || { printf 'mode_unavailable\n'; return; }
	now=$(date +%s)
	if read -r stamp cached 2>/dev/null < "$STATUS_CACHE"; then
		case "$stamp" in
			''|*[!0-9]*) ;;
			*) if [ "$now" -ge "$stamp" ] && [ "$((now-stamp))" -lt 45 ]; then
				printf '%s\n' "$cached"
				return
			fi ;;
		esac
	fi
	wait4=$(choose_wait iptables)
	wait6=$(choose_wait ip6tables)
	if ! get_topology iptables; then result=ipv4_unavailable
	elif ! get_topology ip6tables; then result=ipv6_unavailable
	else result=ready
	fi
	local cache_tmp="$STATUS_CACHE.tmp.$$"
	if printf '%s %s\n' "$now" "$result" > "$cache_tmp" 2>/dev/null; then
		mv -f "$cache_tmp" "$STATUS_CACHE" 2>/dev/null || rm -f "$cache_tmp"
	else
		rm -f "$cache_tmp"
	fi
	printf '%s\n' "$result"
}

main() {
	local action="${1:-reload}" lan_devices wan_devices wait4 wait6 attempt=0 max_attempts=5
	umask 077
	[ "$action" != status ] || { pause_status; return; }
	case "$action" in
		reload) : > "$PENDING" || { error 'Cannot queue firewall reload'; return 1; } ;;
		retry|deferred) needs_reapply || return 0 ;;
	esac
	if [ "$action" = deferred ]; then
		# Allow just one deferred worker per firewall. Cron remains a fallback.
		exec 8>"$LOCK.worker" && flock -n 8 || return 0
		max_attempts=25
	fi
	# A kernel-owned lock expires when the last process holding fd 9 exits.
	if ! command -v flock >/dev/null || ! { exec 9>"$LOCK"; }; then
		error 'Pause lock is unavailable'
		return 1
	fi
	while ! flock -n 9 2>/dev/null; do
		attempt=$((attempt + 1))
		if [ "$attempt" -ge "$max_attempts" ]; then
			if [ "$action" = reload ]; then
				(trap '' HUP; exec /bin/sh "$INCLUDE_PATH" deferred) </dev/null >/dev/null 2>&1 9>&- &
				logger -t xmir-pause 'Firewall reload queued while device pause lock is busy'
				return 0
			fi
			error 'Pause settings are busy'
			return 1
		fi
		sleep 1
	done
	rm -f "$STATUS_CACHE"
	case "$action" in
		reload|retry|deferred)
			if [ ! -s "$PAUSED_FILE" ]; then reapply_policy; return; fi
			;;
	esac
	wait4=$(choose_wait iptables)
	wait6=$(choose_wait ip6tables)
	if [ -z "$wait4" ] || [ -z "$wait6" ]; then
		error 'Cannot read IPv4 and IPv6 firewall rules'
		return 1
	fi
	work=$(mktemp -d /tmp/xmir-pause.XXXXXX) || { error 'Cannot create pause staging directory'; return 1; }
	trap '[ -z "$work" ] || { rm -f "$work/pending" "$work/sorted" "$work/apply.log" "$work/restore.log"; rmdir "$work"; }' EXIT
	trap 'exit 1' HUP INT TERM

	case "$action" in
		pause|resume) update_policy "$action" "$2" "$3" ;;
		reload|retry|deferred) reapply_policy ;;
		uninstall)
			clear_policy && unregister_include &&
				rm -f "$PAUSED_FILE" "$PENDING" "$APPLYING" "$VERIFIED"
			;;
		*) return 1 ;;
	esac
}

main "$@"
