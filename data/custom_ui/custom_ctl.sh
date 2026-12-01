#!/bin/sh
# Control backend for Xiaomi CR8806 Custom Panel

DATA_DIR="/data/xmir_custom"
CONF_FILE="$DATA_DIR/settings.conf"
FEAT_FILE="$DATA_DIR/features.conf"
DNS_CONF="/etc/dnsmasq.d/xmir_dns.conf"
BLK_CONF="/etc/dnsmasq.d/xmir_privacy.conf"
ADB_CONF="/tmp/dnsmasq.d/xmir_adblock.conf"
XQ_DIR="/usr/lib/lua/xiaoqiang"
XQ_MIRROR="/tmp/_usr_lib_lua_xiaoqiang"
TRAFFIC_SH="/etc/crontabs/patches/custom_ui/traffic_stat.sh"

mkdir -p "$DATA_DIR" /etc/dnsmasq.d /tmp/dnsmasq.d 2>/dev/null
[ -f "$CONF_FILE" ] || : > "$CONF_FILE"
[ -f "$FEAT_FILE" ] || : > "$FEAT_FILE"

conf_get() {
	awk -F'=' -v k="$1" '$1 == k {print $2; exit}' "$CONF_FILE" 2>/dev/null
}

conf_set() {
	local k="$1" v="$2"
	grep -v "^${k}=" "$CONF_FILE" 2>/dev/null > "${CONF_FILE}.tmp"
	echo "${k}=${v}" >> "${CONF_FILE}.tmp"
	mv -f "${CONF_FILE}.tmp" "$CONF_FILE"
}

feat_get() {
	awk -F'=' -v k="$1" '$1 == k {print $2; exit}' "$FEAT_FILE" 2>/dev/null
}

feat_set() {
	local k="$1" v="$2"
	grep -v "^${k}=" "$FEAT_FILE" 2>/dev/null > "${FEAT_FILE}.tmp"
	echo "${k}=${v}" >> "${FEAT_FILE}.tmp"
	mv -f "${FEAT_FILE}.tmp" "$FEAT_FILE"
}

is_svc_enabled() {
	ls /etc/rc.d/S*"$1" >/dev/null 2>&1 && echo 1 || echo 0
}

is_proc_running() {
	pgrep -f "$1" >/dev/null 2>&1 && echo 1 || echo 0
}

reload_dnsmasq_safe() {
	if dnsmasq --test -C /var/etc/dnsmasq.conf.cfg* >/dev/null 2>&1 || dnsmasq --test >/dev/null 2>&1; then
		/etc/init.d/dnsmasq restart >/dev/null 2>&1
		return 0
	fi
	return 1
}

SERVICE_BACKUP="$DATA_DIR/service-backup"
CRONTAB=/etc/crontabs/root
WOLINK_HOOK=/etc/hotplug.d/iface/99-china_unicom_wolink_restart
WOLINK_DISABLED=/etc/hotplug.d/iface/.xmir-wolink-disabled
SERVICES="telemetry isp_bloat ota plugincenter mobile_accel telnet pppoe_server smartcontroller miot_wifi upnp igmpproxy front_led ssh"
RECOMMENDED="telemetry isp_bloat ota plugincenter mobile_accel"

# Serialize panel changes and keep the first snapshot until it is restored.
lock_services() {
	umask 077
	mkdir /tmp/xmir-service-lock || return 1
	trap 'rmdir /tmp/xmir-service-lock' EXIT
	trap 'exit 1' HUP INT TERM
}

remember() {
	local file="$1" value="$2"
	[ -f "$file" ] && return 0
	printf '%s\n' "$value" > "$file.tmp" && mv -f "$file.tmp" "$file"
}

restart_cron() {
	/etc/init.d/cron reload >/dev/null 2>&1 || /etc/init.d/cron restart >/dev/null 2>&1
}

managed_cron() {
	local pattern="$1" mode="$2"
	[ -f "$CRONTAB" ] || return 0
	if [ "$mode" = off ]; then
		sed -i "/${pattern}/s/^[[:space:]]*[^#[:space:]]/# xmir-disabled: &/" "$CRONTAB" || return 1
	else
		sed -i "/${pattern}/s/^# xmir-disabled: //" "$CRONTAB" || return 1
	fi
	restart_cron
}

wolink_hook() {
	local mode="$1"
	if [ "$mode" = off ]; then
		[ -e "$WOLINK_HOOK" ] || return 0
		[ ! -e "$WOLINK_DISABLED" ] || return 1
		mv "$WOLINK_HOOK" "$WOLINK_DISABLED"
	else
		[ -e "$WOLINK_DISABLED" ] || return 0
		[ ! -e "$WOLINK_HOOK" ] || return 1
		mv "$WOLINK_DISABLED" "$WOLINK_HOOK"
	fi
}

managed_uci() {
	local key="$1" value="$2" original
	if original=$(uci -q get "$key"); then
		remember "$snapshot/value.$key" "set:$original" || return 1
	else
		remember "$snapshot/value.$key" unset || return 1
	fi
	uci -q set "$key=$value" && uci -q commit "${key%%.*}"
}

managed_service() {
	local svc="$1" mode="$2" proc="${3:-}"
	local init="/etc/init.d/$svc" running=0
	[ -x "$init" ] || return 1
	if [ -n "$proc" ] && pidof "$proc" >/dev/null 2>&1; then running=1; fi
	remember "$snapshot/init.$svc" "$(is_svc_enabled "$svc") $running $proc" || return 1
	if [ "$mode" = off ]; then
		"$init" disable >/dev/null 2>&1 || return 1
		# cron_fixup only creates its job at boot. It has no daemon to stop.
		[ "$svc" = cron_fixup ] || "$init" stop >/dev/null 2>&1
		if [ -n "$proc" ] && pidof "$proc" >/dev/null 2>&1; then
			killall "$proc" >/dev/null 2>&1 || return 1
			if pidof "$proc" >/dev/null 2>&1; then
				sleep 1
				pidof "$proc" >/dev/null 2>&1 && return 1
			fi
		fi
		[ "$(is_svc_enabled "$svc")" = 0 ]
	else
		"$init" enable >/dev/null 2>&1 || return 1
		case "$svc" in cron_fixup|mobile_accel) return 0 ;; esac
		"$init" start >/dev/null 2>&1
	fi
}

privacy_reload() {
	# Stock dnsmasq copies snippets into its runtime confdir on startup.
	local dir item
	for item in /var/etc/dnsmasq.conf.*; do
		[ -f "$item" ] || continue
		dir=$(sed -n 's/^conf-dir=\([^,]*\).*/\1/p' "$item" | head -n 1)
		[ -n "$dir" ] || continue
		[ "$dir" = "${BLK_CONF%/*}" ] || rm -f "$dir/${BLK_CONF##*/}" || return 1
	done
	rm -f "/tmp/dnsmasq.d/${BLK_CONF##*/}" &&
		/etc/init.d/dnsmasq restart >/dev/null 2>&1
}

miot_section() {
	local section
	for section in $(uci -q show wireless | sed -n 's/^wireless\.\([^=]*\)=wifi-iface$/\1/p'); do
		if [ "$(uci -q get "wireless.$section.ifname")" = wl13 ] ||
		   [ "$(uci -q get "wireless.$section.network")" = miot ]; then
			printf '%s\n' "$section"
			return 0
		fi
	done
	return 1
}

set_service() {
	local name="$1" mode="$2" section active
	local snapshot="$SERVICE_BACKUP/$name"
	mkdir -p "$snapshot" || return 1
	case "$name" in
		telemetry)
			if [ ! -f "$snapshot/privacy.saved" ]; then
				if [ -f "$BLK_CONF" ]; then
					cp -p "$BLK_CONF" "$snapshot/privacy.conf" || return 1
				fi
				remember "$snapshot/privacy.saved" yes || return 1
			fi
			if [ "$mode" = off ]; then
				cat > "$BLK_CONF.tmp" <<'RULES' || return 1
local=/log.miwifi.com/
local=/s.miwifi.com/
local=/tracking.miui.com/
local=/data.mistat.xiaomi.com/
RULES
				mv -f "$BLK_CONF.tmp" "$BLK_CONF" || return 1
			else
				rm -f "$BLK_CONF" || return 1
			fi
			privacy_reload
			;;
		isp_bloat)
			wolink_hook "$mode" &&
			managed_service CuInformLoad "$mode" CuInformLoader &&
			managed_service wolink "$mode" wolink &&
			managed_service elink "$mode" elink
			;;
		ota)
			managed_service cron_fixup "$mode" &&
			managed_uci otapred.settings.enabled "$([ "$mode" = on ] && echo 1 || echo 0)" &&
			managed_cron otapredownload "$mode"
			;;
		plugincenter)
			managed_service plugincenter "$mode" plugincenter &&
			managed_service plugin_start_script.sh "$mode"
			;;
		mobile_accel)
			# The vendor disable command deletes active client records. Let those
			# sessions expire before disabling background checks.
			active=$(uci -q get mobile_accel.settings.client_active)
			if [ "$mode" = off ] && [ "${active:-0}" -gt 0 ]; then
				return 1
			fi
			managed_uci mobile_accel.settings.enabled "$([ "$mode" = on ] && echo 1 || echo 0)" &&
			managed_service mobile_accel "$mode" &&
			managed_cron 'mobile_accel\.sh' "$mode"
			;;
		telnet) return 1 ;; # Read-only in Control Center
		pppoe_server) managed_service pppoe-server "$mode" pppoe-server ;;
		smartcontroller)
			managed_service smartcontroller "$mode" smartcontroller &&
			managed_cron 'startscene_crontab\.lua' "$mode"
			;;
		miot_wifi)
			section=$(miot_section) &&
			managed_uci "wireless.$section.disabled" "$([ "$mode" = on ] && echo 0 || echo 1)" &&
			ifconfig wl13 "$([ "$mode" = on ] && echo up || echo down)"
			;;
		upnp)
			managed_uci upnpd.config.enable_upnp "$([ "$mode" = on ] && echo 1 || echo 0)" &&
			managed_service miniupnpd "$mode" miniupnpd
			;;
		igmpproxy) managed_service igmpproxy "$mode" igmpproxy ;;
		front_led)
			remember "$snapshot/led" "$(conf_get svc_front_led)" &&
			xqled "$([ "$mode" = on ] && echo sys_ok || echo sys_off)" &&
			conf_set svc_front_led "$mode"
			;;
		ssh) return 1 ;; # Read-only in Control Center
	esac
}

restore_service() {
	local name="$1" file key original enabled running proc init pattern=''
	local snapshot="$SERVICE_BACKUP/$name"
	[ -d "$snapshot" ] || return 0
	for file in "$snapshot"/value.*; do
		[ -f "$file" ] || continue
		key=${file##*/value.}
		IFS= read -r original < "$file" || return 1
		case "$original" in
			set:*) uci -q set "$key=${original#set:}" || return 1 ;;
			unset) if uci -q get "$key" >/dev/null; then uci -q delete "$key" || return 1; fi ;;
			*) return 1 ;;
		esac
		uci -q commit "${key%%.*}" || return 1
		if [ "$name" = miot_wifi ]; then
			ifconfig wl13 "$([ "$original" = set:1 ] && echo down || echo up)" || return 1
		fi
	done
	case "$name" in
		ota) pattern=otapredownload ;;
		mobile_accel) pattern='mobile_accel\.sh' ;;
		smartcontroller) pattern='startscene_crontab\.lua' ;;
	esac
	[ -z "$pattern" ] || managed_cron "$pattern" on || return 1
	for file in "$snapshot"/init.*; do
		[ -f "$file" ] || continue
		init="/etc/init.d/${file##*/init.}"
		read -r enabled running proc < "$file" || return 1
		if [ "$enabled" = 1 ]; then
			"$init" enable >/dev/null 2>&1 || return 1
		else
			"$init" disable >/dev/null 2>&1 || return 1
		fi
		if [ -n "$proc" ]; then
			if [ "$running" = 1 ]; then
				"$init" start >/dev/null 2>&1 || return 1
			elif pidof "$proc" >/dev/null 2>&1; then
				"$init" stop >/dev/null 2>&1 || return 1
			fi
		fi
	done
	if [ "$name" = isp_bloat ]; then
		wolink_hook on || return 1
	fi
	if [ -f "$snapshot/privacy.saved" ]; then
		if [ -f "$snapshot/privacy.conf" ]; then
			cp -p "$snapshot/privacy.conf" "$BLK_CONF" || return 1
		else
			rm -f "$BLK_CONF" || return 1
		fi
		privacy_reload || return 1
	fi
	if [ -f "$snapshot/led" ]; then
		IFS= read -r original < "$snapshot/led" || return 1
		xqled "$([ "$original" = off ] && echo sys_off || echo sys_ok)" &&
		conf_set svc_front_led "$original" || return 1
	fi
	rm -rf "$snapshot"
}

do_service_action() {
	local action="$1" name mode failed=''
	shift
	lock_services || { echo '{"ok":false,"err":"Another service change is running"}'; return 1; }
	case "$action" in
		toggle_service|restore_service)
			name="$1"
			mode="$2"
			case "$name" in
				ssh|telnet) echo '{"ok":false,"err":"SSH and Telnet are read-only"}'; return 1 ;;
				*[!a-z_]*|"") echo '{"ok":false,"err":"Unknown service"}'; return 1 ;;
			esac
			case " $SERVICES " in
				*" $name "*) ;;
				*) echo '{"ok":false,"err":"Unknown service"}'; return 1 ;;
			esac
			if [ "$action" = restore_service ]; then
				restore_service "$name" || failed="$name"
			else
				case "$mode" in on|off) ;; *) echo '{"ok":false,"err":"Invalid mode"}'; return 1 ;; esac
				set_service "$name" "$mode" || failed="$name"
			fi
			;;
		apply_recommended)
			for name in $RECOMMENDED; do
				set_service "$name" off || failed="${failed:+$failed, }$name"
			done
			;;
		restore_services)
			for name in $SERVICES; do
				case "$name" in ssh|telnet) continue ;; esac
				restore_service "$name" || failed="${failed:+$failed, }$name"
			done
			;;
	esac
	if [ -n "$failed" ]; then
		printf '{"ok":false,"err":"Check or restore: %s"}\n' "$failed"
		return 1
	fi
	echo '{"ok":true}'
}

dns_clean_runtime() {
	local conf_name="${1##*/}" dir item
	for item in /var/etc/dnsmasq.conf.*; do
		[ -f "$item" ] || continue
		dir=$(sed -n 's/^conf-dir=\([^,]*\).*/\1/p' "$item" | head -n 1)
		[ -n "$dir" ] || continue
		[ "$dir" = "${1%/*}" ] || rm -f "$dir/$conf_name"
	done
	rm -f "/tmp/dnsmasq.d/$conf_name"
}

do_set_dns() {
	local preset="$1"
	local bak="/tmp/xmir_dns.bak.$$"
	local had_bak=0
	if [ -f "$DNS_CONF" ]; then
		cp -f "$DNS_CONF" "$bak" && had_bak=1
	fi

	case "$preset" in
		isp)
			rm -f "$DNS_CONF"
			dns_clean_runtime "$DNS_CONF"
			;;
		adguard)
			cat <<'EOF' > "$DNS_CONF"
no-resolv
server=94.140.14.14
server=94.140.15.15
EOF
			;;
		cloudflare)
			cat <<'EOF' > "$DNS_CONF"
no-resolv
server=1.1.1.1
server=1.0.0.1
EOF
			;;
		google)
			cat <<'EOF' > "$DNS_CONF"
no-resolv
server=8.8.8.8
server=8.8.4.4
EOF
			;;
		quad9)
			cat <<'EOF' > "$DNS_CONF"
no-resolv
server=9.9.9.9
server=149.112.112.112
EOF
			;;
		*)
			rm -f "$bak"
			echo '{"ok":false,"err":"invalid dns preset"}'
			return 1
			;;
	esac

	if ! /etc/init.d/dnsmasq restart >/dev/null 2>&1; then
		# Roll back previous DNS config and verify rollback restart
		if [ "$had_bak" = "1" ]; then
			mv -f "$bak" "$DNS_CONF"
		else
			rm -f "$DNS_CONF"
			dns_clean_runtime "$DNS_CONF"
		fi
		if /etc/init.d/dnsmasq restart >/dev/null 2>&1; then
			echo '{"ok":false,"err":"dnsmasq restart failed; previous DNS config restored"}'
		else
			echo '{"ok":false,"err":"dnsmasq restart failed AND rollback restart failed — check DNS via SSH"}'
		fi
		return 1
	fi
	rm -f "$bak"
	conf_set "dns_preset" "$preset"

	local dns_check="ok"
	if command -v nslookup >/dev/null 2>&1; then
		nslookup google.com 127.0.0.1 >/dev/null 2>&1 || dns_check="unverified"
	fi
	printf '{"ok":true,"dns_check":"%s"}\n' "$dns_check"
}

WD_FAIL_FILE="/tmp/xmir_watchdog.fails"
WD_COOL_FILE="/tmp/xmir_watchdog.last"
WD_LOG_FILE="/tmp/xmir_watchdog.log"
WD_LOCK_DIR="/tmp/xmir_watchdog.lock"
WD_RETRY_FILE="/tmp/xmir_watchdog.up_retry"
WD_HALT_FILE="/tmp/xmir_watchdog.halted"
CTL_SELF="/etc/crontabs/patches/custom_ui/custom_ctl.sh"
GSHEET_CONF="$DATA_DIR/gsheet.conf"
GSHEET_LOG="/tmp/xmir_gsheet.log"
GSHEET_QUEUE="/tmp/xmir_gsheet_queue.tsv"
GSHEET_INFLIGHT="/tmp/xmir_gsheet_inflight.tsv"

do_toggle_watchdog() {
	local mode="$1"
	case "$mode" in
		off|monitor|reconnect) ;;
		*) echo '{"ok":false,"err":"invalid mode (use off, monitor, reconnect)"}'; return 1 ;;
	esac
	if [ -f "$CRONTAB" ]; then
		grep -v "watchdog_tick" "$CRONTAB" > "${CRONTAB}.tmp" 2>/dev/null
		if [ "$mode" != "off" ]; then
			echo "*/5 * * * * $CTL_SELF watchdog_tick >/dev/null 2>&1" >> "${CRONTAB}.tmp"
		fi
		mv -f "${CRONTAB}.tmp" "$CRONTAB"
		restart_cron
	fi
	rm -f "$WD_FAIL_FILE" "$WD_RETRY_FILE" "$WD_HALT_FILE"
	conf_set "watchdog" "$mode"
	echo '{"ok":true}'
}

do_clear_watchdog_error() {
	# Only clears halted/retry/fail state — does NOT trigger an immediate WAN reconnect
	rm -f "$WD_HALT_FILE" "$WD_RETRY_FILE" "$WD_FAIL_FILE"
	echo "$(date '+%Y-%m-%d %H:%M:%S') Watchdog error state cleared by user" > "$WD_LOG_FILE"
	echo '{"ok":true}'
}

wd_probe_internet() {
	# Static probe targets only (routes verified via ip route get)
	if ping -c 1 -W 3 1.1.1.1 >/dev/null 2>&1 || ping -c 1 -W 3 94.140.14.14 >/dev/null 2>&1; then
		return 0
	fi
	# Any verified TLS/HTTP response proves reachability, regardless of HTTP status.
	[ "$(date +%s)" -gt 1700000000 ] || return 2
	curl -sI --connect-timeout 4 --max-time 6 "https://1.1.1.1" >/dev/null 2>&1
	case "$?" in
		0) return 0 ;;
		7|28) return 1 ;; # Connection failed or timed out.
		*) return 2 ;;   # TLS, CA, curl configuration or other inconclusive error.
	esac
}

wd_wan_is_up() {
	if command -v ubus >/dev/null 2>&1; then
		ubus call network.interface.wan status 2>/dev/null | grep -q '"up":[[:space:]]*true'
		return $?
	fi
	ip route show default 2>/dev/null | grep -q '^default '
}

wd_route_matches_wan() {
	# Verify BOTH static probe targets (1.1.1.1 and 94.140.14.14) route through the confirmed WAN l3_device
	local wan_dev="" rdev1="" rdev2=""
	command -v ubus >/dev/null 2>&1 && wan_dev=$(ubus call network.interface.wan status 2>/dev/null | awk -F'"' '/"l3_device":/{print $4; exit}')
	[ -n "$wan_dev" ] || return 1
	rdev1=$(ip route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')
	rdev2=$(ip route get 94.140.14.14 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')
	[ "$rdev1" = "$wan_dev" ] && [ "$rdev2" = "$wan_dev" ]
}

do_watchdog_tick() {
	local mode=$(conf_get watchdog)
	[ "$mode" = "monitor" ] || [ "$mode" = "reconnect" ] || return 0
	[ -f "$WD_HALT_FILE" ] && return 0

	mkdir "$WD_LOCK_DIR" 2>/dev/null || return 0
	trap 'rmdir "$WD_LOCK_DIR" 2>/dev/null' EXIT

	# Skip in AP / Repeater / Mesh sub-node modes
	local netmode=$(uci -q get xiaoqiang.common.NETMODE)
	case "$netmode" in
		lanapmode|wifiapmode|whc_re|agent) return 0 ;;
	esac

	# Skip if WAN is manually disabled in config
	if [ "$(uci -q get network.wan.disabled)" = "1" ] || [ "$(uci -q get network.wan.auto)" = "0" ]; then
		return 0
	fi

	# Bounded up-only retry ONLY if Watchdog itself brought WAN down (WD_RETRY_FILE present)
	if [ "$mode" = "reconnect" ] && [ -f "$WD_RETRY_FILE" ]; then
		rm -f "$WD_RETRY_FILE"
		if ! wd_wan_is_up; then
			local retry_rc=1
			if command -v ubus >/dev/null 2>&1; then
				ubus call network.interface.wan up >/dev/null 2>&1
				retry_rc=$?
			else
				ifup wan >/dev/null 2>&1
				retry_rc=$?
			fi
			sleep 5
			if [ "$retry_rc" -eq 0 ] && wd_wan_is_up; then
				local r_probe=0
				wd_probe_internet || r_probe=$?
				if [ "$r_probe" -eq 0 ]; then
					echo "$(date '+%Y-%m-%d %H:%M:%S') Retry WAN up succeeded (Internet restored)" > "$WD_LOG_FILE"
					echo "$(date +%s)" > "$WD_COOL_FILE"
					echo "0" > "$WD_FAIL_FILE"
				elif [ "$r_probe" -eq 2 ]; then
					echo "$(date '+%Y-%m-%d %H:%M:%S') Retry WAN up succeeded (HTTPS probe inconclusive — check TLS/clock)" > "$WD_LOG_FILE"
					echo "$(date +%s)" > "$WD_COOL_FILE"
					echo "0" > "$WD_FAIL_FILE"
				else
					echo "1" > "$WD_HALT_FILE"
					echo "$(date '+%Y-%m-%d %H:%M:%S') HALTED: WAN up after retry but Internet still unreachable — manual check & Clear Error required" > "$WD_LOG_FILE"
				fi
			else
				echo "1" > "$WD_HALT_FILE"
				echo "$(date '+%Y-%m-%d %H:%M:%S') HALTED: Final WAN up retry failed — manual check & Clear Error required" > "$WD_LOG_FILE"
			fi
			return 0
		fi
	fi

	# If WAN is already down (e.g. manual ifdown) and Watchdog did NOT bring it down, do not auto-up
	if ! wd_wan_is_up; then
		echo "$(date '+%Y-%m-%d %H:%M:%S') WAN is down externally (skipped)" > "$WD_LOG_FILE"
		return 0
	fi

	# Verify probe route targets confirmed WAN l3_device; if unverifiable, downgrade to monitor-only
	local route_ok=0
	wd_route_matches_wan && route_ok=1

	local probe_rc=0
	wd_probe_internet || probe_rc=$?
	if [ "$probe_rc" -eq 0 ]; then
		if [ -f "$WD_FAIL_FILE" ] && [ "$(cat "$WD_FAIL_FILE" 2>/dev/null)" -ge 3 ] 2>/dev/null; then
			echo "$(date '+%Y-%m-%d %H:%M:%S') Internet recovered" > "$WD_LOG_FILE"
		fi
		echo "0" > "$WD_FAIL_FILE"
		return 0
	fi

	if [ "$probe_rc" -eq 2 ]; then
		echo "0" > "$WD_FAIL_FILE"
		echo "$(date '+%Y-%m-%d %H:%M:%S') [Monitor] HTTPS probe inconclusive (check TLS, clock or curl); reconnect skipped" > "$WD_LOG_FILE"
		return 0
	fi

	local fails=0
	[ -f "$WD_FAIL_FILE" ] && read fails < "$WD_FAIL_FILE"
	fails=$((fails + 1))
	echo "$fails" > "$WD_FAIL_FILE"
	if [ "$fails" -lt 3 ]; then
		return 0
	fi

	if [ "$mode" = "monitor" ] || [ "$route_ok" = "0" ]; then
		echo "$(date '+%Y-%m-%d %H:%M:%S') [Monitor] Offline (${fails} checks; route_verified=${route_ok})" > "$WD_LOG_FILE"
		return 0
	fi

	local now_ts=$(date +%s) last_ts=0
	[ -f "$WD_COOL_FILE" ] && read last_ts < "$WD_COOL_FILE"
	if [ $((now_ts - last_ts)) -lt 3600 ]; then
		return 0
	fi

	echo "$(date '+%Y-%m-%d %H:%M:%S') WAN offline (3 checks), reconnecting..." > "$WD_LOG_FILE"
	local down_rc=1 up_rc=1
	if command -v ubus >/dev/null 2>&1; then
		ubus call network.interface.wan down >/dev/null 2>&1
		down_rc=$?
		if [ "$down_rc" -ne 0 ]; then
			echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: WAN down failed (rc=$down_rc), aborted reconnect" > "$WD_LOG_FILE"
			return 1
		fi
		sleep 2
		ubus call network.interface.wan up >/dev/null 2>&1
		up_rc=$?
	else
		ifdown wan >/dev/null 2>&1
		down_rc=$?
		if [ "$down_rc" -ne 0 ]; then
			echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: ifdown wan failed (rc=$down_rc), aborted reconnect" > "$WD_LOG_FILE"
			return 1
		fi
		sleep 2
		ifup wan >/dev/null 2>&1
		up_rc=$?
	fi

	local i=0 wan_up=0
	while [ "$i" -lt 6 ]; do
		sleep 2
		if wd_wan_is_up; then wan_up=1; break; fi
		i=$((i + 1))
	done

	if [ "$up_rc" -ne 0 ] || [ "$wan_up" -eq 0 ]; then
		echo "1" > "$WD_RETRY_FILE"
		echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: WAN up failed after down (1 bounded up-only retry scheduled)" > "$WD_LOG_FILE"
		return 1
	fi

	echo "$now_ts" > "$WD_COOL_FILE"
	echo "0" > "$WD_FAIL_FILE"
	local post_probe=0
	wd_probe_internet || post_probe=$?
	if [ "$post_probe" -eq 0 ]; then
		echo "$(date '+%Y-%m-%d %H:%M:%S') WAN reconnected & Internet verified OK" > "$WD_LOG_FILE"
	elif [ "$post_probe" -eq 2 ]; then
		echo "$(date '+%Y-%m-%d %H:%M:%S') WAN reconnected (HTTPS probe inconclusive — cooldown 60m)" > "$WD_LOG_FILE"
	else
		echo "$(date '+%Y-%m-%d %H:%M:%S') WAN up but Internet still unreachable (cooldown 60m)" > "$WD_LOG_FILE"
	fi
}

json_escape() {
	printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/\r//g' | awk 'BEGIN{ORS=""} {if(NR>1) printf "\\n"; printf "%s", $0}'
}

classify_wan_ip() {
	local wan_ip="$1" pub_ip="$2"
	[ -z "$wan_ip" ] && { echo "unknown"; return; }
	if [ -n "$pub_ip" ] && [ "$wan_ip" = "$pub_ip" ]; then
		echo "direct_public"
		return
	fi
	awk -v ip="$wan_ip" 'BEGIN {
		n = split(ip, a, ".");
		if (n != 4) { print "unknown"; exit }
		o1 = a[1] + 0; o2 = a[2] + 0;
		if (o1 == 100 && o2 >= 64 && o2 <= 127) print "cgnat";
		else if (o1 == 10 || (o1 == 172 && o2 >= 16 && o2 <= 31) || (o1 == 192 && o2 == 168)) print "private_nat";
		else print "different_nat";
	}'
}

do_diag() {
	local kind="$1" target="$2" out="" rc=0
	case "$kind" in
		ping)
			[ -z "$target" ] && target="94.140.14.14"
			case "$target" in *[!A-Za-z0-9.-]*|"") echo '{"ok":false,"status":"fail","err":"invalid host"}'; return 1 ;; esac
			out=$(ping -c 3 -W 2 "$target" 2>&1)
			rc=$?
			out=$(printf '%s\n' "$out" | tail -n 6)
			if [ "$rc" -eq 0 ]; then
				printf '{"ok":true,"status":"ok","out":"%s"}\n' "$(json_escape "$out")"
			else
				printf '{"ok":false,"status":"fail","out":"%s","err":"Ping failed"}\n' "$(json_escape "$out")"
			fi
			;;
		public_ip)
			local wan_ip="" pub_ip="" nat_type="unknown"
			if command -v ubus >/dev/null 2>&1; then
				wan_ip=$(ubus call network.interface.wan status 2>/dev/null | awk -F'"' '/"address":/{print $4; exit}')
			fi
			pub_ip=$(curl -fsSL --connect-timeout 5 --max-time 8 https://api.ipify.org 2>/dev/null | tr -cd '0-9.')
			nat_type=$(classify_wan_ip "$wan_ip" "$pub_ip")
			if [ -n "$pub_ip" ]; then
				printf '{"ok":true,"status":"ok","wan_ip":"%s","pub_ip":"%s","nat_type":"%s"}\n' "${wan_ip:-N/A}" "$pub_ip" "$nat_type"
			else
				printf '{"ok":false,"status":"fail","wan_ip":"%s","pub_ip":"Unavailable","nat_type":"%s","err":"Could not reach api.ipify.org"}\n' "${wan_ip:-N/A}" "$nat_type"
			fi
			;;
		dns_test)
			[ -z "$target" ] && target="doubleclick.net"
			case "$target" in *[!A-Za-z0-9.-]*|"") echo '{"ok":false,"status":"error","err":"invalid domain"}'; return 1 ;; esac
			if command -v nslookup >/dev/null 2>&1; then
				out=$(nslookup "$target" 127.0.0.1 2>&1)
				rc=$?
				out=$(printf '%s\n' "$out" | head -n 14)
				local dns_st=$(printf '%s\n' "$out" | awk -v rc="$rc" '
				BEGIN { in_ans=0; zero=0; real=0; nxd=0; err=0 }
				tolower($0) ~ /timed out|no servers could be reached|connection refused|servfail/ { err=1 }
				tolower($0) ~ /nxdomain|non-existent domain/ { nxd=1 }
				/^Name:[[:space:]]/ { in_ans=1; next }
				in_ans && /^Address([[:space:]]+[0-9]+)?:/ {
					line=$0; sub(/^Address([[:space:]]+[0-9]+)?:[[:space:]]*/, "", line);
					split(line, tok, /[[:space:]]+/); ip=tok[1];
					if (ip == "0.0.0.0" || ip == "::" || ip == "0:0:0:0:0:0:0:0") zero++;
					else if (ip != "") real++;
				}
				END {
					if (err) print "error";
					else if (nxd && zero == 0 && real == 0) print "nxdomain";
					else if (zero > 0 && real == 0) print "zero_ip";
					else if (zero > 0 && real > 0) print "mixed";
					else if (real > 0 && rc == 0) print "resolved";
					else print "error";
				}')
				local ok_flag="true"
				[ "$dns_st" = "error" ] && ok_flag="false"
				printf '{"ok":%s,"status":"%s","out":"%s"}\n' "$ok_flag" "$dns_st" "$(json_escape "$out")"
			else
				out=$(ping -c 1 -W 2 "$target" 2>&1 | head -n 4)
				rc=$?
				[ "$rc" -eq 0 ] && printf '{"ok":true,"status":"resolved","out":"%s"}\n' "$(json_escape "$out")" || printf '{"ok":false,"status":"error","out":"%s"}\n' "$(json_escape "$out")"
			fi
			;;
		*)
			echo '{"ok":false,"status":"error","err":"invalid diag type"}'
			return 1
			;;
	esac
}

do_set_gsheet() {
	local enabled="$1" url="$2" secret="$3"
	[ "$enabled" = "0" ] || [ "$enabled" = "1" ] || { echo '{"ok":false,"err":"invalid enabled flag"}'; return 1; }
	local old_url="" old_sec=""
	if [ -f "$GSHEET_CONF" ]; then
		old_url=$(awk -F'=' '$1=="url"{sub(/^[^=]*=/,""); print; exit}' "$GSHEET_CONF")
		old_sec=$(awk -F'=' '$1=="secret"{sub(/^[^=]*=/,""); print; exit}' "$GSHEET_CONF")
	fi
	[ -z "$url" ] && url="$old_url"
	[ -z "$secret" ] && secret="$old_sec"
	if [ "$enabled" = "1" ]; then
		case "$url" in
			https://script.google.com/macros/s/*/exec) ;;
			*) echo '{"ok":false,"err":"URL must be https://script.google.com/macros/s/.../exec"}'; return 1 ;;
		esac
		[ -n "$secret" ] || { echo '{"ok":false,"err":"Secret token is required"}'; return 1; }
	fi
	umask 077
	printf 'enabled=%s\nurl=%s\nsecret=%s\n' "$enabled" "$url" "$secret" > "${GSHEET_CONF}.tmp" &&
		mv -f "${GSHEET_CONF}.tmp" "$GSHEET_CONF" &&
		chmod 600 "$GSHEET_CONF"
	echo '{"ok":true}'
}

do_test_gsheet() {
	[ -x "$TRAFFIC_SH" ] || { echo '{"ok":false,"err":"traffic_stat.sh missing"}'; return 1; }
	"$TRAFFIC_SH" push_gsheet
}

do_set_wifi_country() {
	local cc="$1"
	case "$cc" in
		CN|US|AU) ;;
		*) echo '{"ok":false,"err":"invalid country"}'; return 1 ;;
	esac
	for dev in $(uci -q show wireless | awk -F'.' '/=wifi-device/{print $2}' | awk -F'=' '{print $1}'); do
		uci -q set "wireless.${dev}.country=${cc}"
	done
	uci -q commit wireless
	conf_set "wifi_country" "$cc"
	wifi reload >/dev/null 2>&1 &
	echo '{"ok":true}'
}

apply_xqfeatures_overlay() {
	local has_any=0
	grep -q '=[01]$' "$FEAT_FILE" 2>/dev/null && has_any=1
	if [ "$has_any" = "0" ]; then
		return 0
	fi
	if ! mount | grep -q " on $XQ_DIR "; then
		mkdir -p "$XQ_MIRROR"
		cp -rf "$XQ_DIR"/* "$XQ_MIRROR"/
		[ -f "$XQ_MIRROR/XQFeatures.orig.lua" ] || cp -f "$XQ_MIRROR/XQFeatures.lua" "$XQ_MIRROR/XQFeatures.orig.lua"
		mount --bind "$XQ_MIRROR" "$XQ_DIR"
	fi
	[ -f "$XQ_DIR/XQFeatures.orig.lua" ] || return 1

	local f_https=$(feat_get https)
	local f_logs=$(feat_get downloadlogs)
	local f_twt=$(feat_get twt)
	local f_mimo=$(feat_get wifi_mu_mimo)

	cat <<EOF > "$XQ_DIR/XQFeatures.lua"
local fn = loadfile("/usr/lib/lua/xiaoqiang/XQFeatures.orig.lua")
local M = fn and fn() or {}
if type(M) == "table" and type(M.FEATURES) == "table" then
	if type(M.FEATURES.system) == "table" then
		$( [ -n "$f_https" ] && echo "M.FEATURES.system.https = \"$f_https\"" )
		$( [ -n "$f_logs" ] && echo "M.FEATURES.system.downloadlogs = \"$f_logs\"" )
	end
	if type(M.FEATURES.wifi) == "table" then
		$( [ -n "$f_twt" ] && echo "M.FEATURES.wifi.twt = \"$f_twt\"" )
		$( [ -n "$f_mimo" ] && echo "M.FEATURES.wifi.wifi_mu_mimo = \"$f_mimo\"" )
	end
end
return M
EOF
	rm -f /tmp/luci-indexcache
	luci-reload >/dev/null 2>&1
}

do_toggle_feature() {
	local key="$1" val="$2"
	case "$key" in
		https|downloadlogs|twt|wifi_mu_mimo) ;;
		*) echo '{"ok":false,"err":"invalid feature"}'; return 1 ;;
	esac
	[ "$val" = "0" ] || [ "$val" = "1" ] || { echo '{"ok":false,"err":"invalid value"}'; return 1; }
	feat_set "$key" "$val"
	apply_xqfeatures_overlay
	echo '{"ok":true}'
}

do_drop_cache() {
	sync
	echo 3 > /proc/sys/vm/drop_caches 2>/dev/null
	echo '{"ok":true}'
}

do_apply_boot() {
	# Re-apply non-persistent RAM configs after reboot
	local pause_script="/etc/crontabs/patches/custom_ui/pause_firewall.sh"
	[ ! -x "$pause_script" ] || "$pause_script" reload >/dev/null 2>&1
	local led=$(conf_get svc_front_led)
	if [ "$led" = "off" ]; then
		xqled sys_off >/dev/null 2>&1
	fi
	apply_xqfeatures_overlay >/dev/null 2>&1
	[ -x "$TRAFFIC_SH" ] && "$TRAFFIC_SH" tick >/dev/null 2>&1
}

system_status_json() {
	# 1. CPU % (1s sample from /proc/stat)
	read _ u1 n1 s1 i1 w1 irq1 sirq1 _ < /proc/stat
	sleep 1 2>/dev/null || true
	read _ u2 n2 s2 i2 w2 irq2 sirq2 _ < /proc/stat
	local cpu_pct=$(awk -v u1="$u1" -v n1="$n1" -v s1="$s1" -v i1="$i1" -v w1="$w1" -v q1="$irq1" -v sq1="$sirq1" \
		-v u2="$u2" -v n2="$n2" -v s2="$s2" -v i2="$i2" -v w2="$w2" -v q2="$irq2" -v sq2="$sirq2" 'BEGIN {
		t1=u1+n1+s1+i1+w1+q1+sq1; t2=u2+n2+s2+i2+w2+q2+sq2;
		dt=t2-t1; di=(i2+w2)-(i1+w1);
		if (dt <= 0) print 0; else printf "%.1f", (dt-di)*100.0/dt;
	}')
	local loadavg=$(awk '{print $1 ", " $2 ", " $3}' /proc/loadavg 2>/dev/null)
	local uptime_s=$(awk '{printf "%.0f", $1}' /proc/uptime 2>/dev/null)

	# 2. RAM (kB)
	set -- $(awk '
		/MemTotal:/{t=$2} /MemFree:/{f=$2} /Buffers:/{b=$2} /^Cached:/{c=$2} /MemAvailable:/{a=$2}
		END {
			if (a == 0) a = f + b + c;
			u = t - a;
			printf "%d %d %d %d", t, u, b+c, f
		}' /proc/meminfo 2>/dev/null)
	local mem_total="${1:-0}" mem_used="${2:-0}" mem_cached="${3:-0}" mem_free="${4:-0}"

	# 3. Temperature (max across thermal zones)
	local temp_c="--"
	for tz in /sys/class/thermal/thermal_zone*/temp; do
		if [ -r "$tz" ]; then
			local raw=$(cat "$tz" 2>/dev/null)
			if [ -n "$raw" ] && [ "$raw" -gt 0 ] 2>/dev/null; then
				if [ "$raw" -gt 1000 ]; then
					temp_c=$(awk -v r="$raw" 'BEGIN{printf "%.1f", r/1000.0}')
				else
					temp_c="$raw"
				fi
				break
			fi
		fi
	done

	# 4. NSS / ECM Offload status
	local nss_on=0
	lsmod 2>/dev/null | grep -qE '^(ecm|qca_nss_drv|shortcut_fe) ' && nss_on=1

	printf '{"cpu":%s,"load":"%s","uptime":%s,"mem_total":%s,"mem_used":%s,"mem_cached":%s,"mem_free":%s,"temp":"%s","nss":%s}' \
		"${cpu_pct:-0}" "$loadavg" "${uptime_s:-0}" "$mem_total" "$mem_used" "$mem_cached" "$mem_free" "$temp_c" "$nss_on"
}

do_status() {
	local scope="$1" system_json='{}'
	if [ "$scope" != "settings" ]; then
		system_json=$(system_status_json)
		if [ "$scope" = "system" ]; then
			printf '{"ok":true,"sys":%s}\n' "$system_json"
			return
		fi
	fi

	# 5. Services status (1 = ON/enabled, 0 = OFF/blocked)
	local st_telemetry=1
	[ -f "$BLK_CONF" ] && st_telemetry=0
	local st_isp=0
	( [ "$(is_svc_enabled CuInformLoad)" = "1" ] || [ "$(is_svc_enabled wolink)" = "1" ] || [ "$(is_svc_enabled elink)" = "1" ] || [ -e "$WOLINK_HOOK" ] ) && st_isp=1
	local st_ota=0
	( [ "$(uci -q get otapred.settings.enabled)" = "1" ] || grep -q "^[^#].*otapredownload" /etc/crontabs/root 2>/dev/null ) && st_ota=1
	local st_plugin=0
	( [ "$(is_svc_enabled plugincenter)" = "1" ] || [ "$(is_svc_enabled plugin_start_script.sh)" = "1" ] ) && st_plugin=1
	local st_accel=0
	( [ "$(is_svc_enabled mobile_accel)" = "1" ] || grep -q "^[^#].*mobile_accel\.sh" /etc/crontabs/root 2>/dev/null ) && st_accel=1
	local st_telnet=$(is_svc_enabled telnet)
	local st_pppoe=$(is_svc_enabled pppoe-server)
	local st_smart=$(is_svc_enabled smartcontroller)
	local st_upnp=$(is_svc_enabled miniupnpd)
	local st_igmp=$(is_svc_enabled igmpproxy)
	local st_ssh=$(is_svc_enabled dropbear)
	local st_led=1
	[ "$(conf_get svc_front_led)" = "off" ] && st_led=0
	local st_miot=1
	for s in $(uci -q show wireless | awk -F'.' '/=wifi-iface/{print $2}' | awk -F'=' '{print $1}'); do
		local ifn=$(uci -q get "wireless.${s}.ifname")
		local net=$(uci -q get "wireless.${s}.network")
		if [ "$ifn" = "wl13" ] || [ "$net" = "miot" ]; then
			[ "$(uci -q get "wireless.${s}.disabled")" = "1" ] && st_miot=0
			break
		fi
	done

	local st_mihome=0
	( [ "$(is_proc_running messagingagent)" = "1" ] || [ "$(is_svc_enabled messagingagent.sh)" = "1" ] ) && st_mihome=1

	# 5b. Detailed service states (batched ps, crontab, /proc/net/tcp{,6})
	local ps_snap cron_snap tcp_binds_ok=0 tcp_binds=""
	ps_snap=$(ps w 2>/dev/null || ps 2>/dev/null)
	[ -r "$CRONTAB" ] && cron_snap=$(grep -v '^[[:space:]]*#' "$CRONTAB" 2>/dev/null)
	if [ -r /proc/net/tcp ] || [ -r /proc/net/tcp6 ]; then
		tcp_binds_ok=1
		tcp_binds=$(awk '
			function hex2dec(h,    i, c, v, n) {
				n = 0; h = toupper(h);
				for (i = 1; i <= length(h); i++) {
					c = substr(h, i, 1);
					v = index("0123456789ABCDEF", c) - 1;
					if (v < 0) return 0;
					n = n * 16 + v;
				}
				return n;
			}
			NR > 1 && $4 == "0A" {
				split($2, a, ":");
				port = hex2dec(a[2]);
				if (port != 22 && port != 23) next;
				if (length(a[1]) == 8) {
					ip = hex2dec(substr(a[1],7,2)) "." hex2dec(substr(a[1],5,2)) "." hex2dec(substr(a[1],3,2)) "." hex2dec(substr(a[1],1,2));
					addr = ip ":" port;
				} else if (a[1] == "00000000000000000000000000000000") {
					addr = "[::]:" port;
				} else if (a[1] == "00000000000000000000000001000000") {
					addr = "[::1]:" port;
				} else {
					addr = "[ipv6]:" port;
				}
				if (!(port SUBSEP addr in seen)) {
					seen[port SUBSEP addr] = 1;
					out[port] = (out[port] ? out[port] ", " : "") addr;
				}
			}
			END {
				for (p in out) print p "|" out[p];
			}
		' /proc/net/tcp /proc/net/tcp6 2>/dev/null)
	fi

	_ps_on() { printf '%s\n' "$ps_snap" | grep -qE "$1" && echo 1 || echo 0; }
	_cron_on() {
		[ -r "$CRONTAB" ] || { echo null; return; }
		printf '%s\n' "$cron_snap" | grep -qE "$1" && echo 1 || echo 0
	}
	_bind_json() {
		[ "$tcp_binds_ok" = "1" ] || { echo null; return; }
		local b
		b=$(printf '%s\n' "$tcp_binds" | awk -F'|' -v p="$1" '$1 == p {print $2; exit}')
		printf '"%s"' "$(json_escape "$b")"
	}

	local p_isp=$(_ps_on '(^|[ /])(CuInformLoader|wolink|elink)([[:space:]]|$)')
	local p_plugin=$(_ps_on '(^|[ /])plugincenter([[:space:]]|$)')
	local p_telnet=$(_ps_on '(^|[ /])telnetd([[:space:]]|$)')
	local p_pppoe=$(_ps_on '(^|[ /])pppoe-server([[:space:]]|$)')
	local p_smart=$(_ps_on '(^|[ /])smartcontroller([[:space:]]|$)')
	local p_upnp=$(_ps_on '(^|[ /])miniupnpd([[:space:]]|$)')
	local p_igmp=$(_ps_on '(^|[ /])igmpproxy([[:space:]]|$)')
	local p_ssh=$(_ps_on '(^|[ /])dropbear([[:space:]]|$)')

	local b_ota=0
	( [ "$(uci -q get otapred.settings.enabled)" = "1" ] || [ "$(is_svc_enabled cron_fixup)" = "1" ] ) && b_ota=1
	local b_accel=0
	( [ "$(is_svc_enabled mobile_accel)" = "1" ] || [ "$(uci -q get mobile_accel.settings.enabled)" = "1" ] ) && b_accel=1

	local c_ota=$(_cron_on 'otapredownload')
	local c_accel=$(_cron_on 'mobile_accel\.sh')
	local c_smart=$(_cron_on 'startscene_crontab\.lua')

	local bind_telnet=$(_bind_json 23)
	local bind_ssh=$(_bind_json 22)

	# 6. Extra tools
	local dns_preset=$(conf_get dns_preset)
	[ -z "$dns_preset" ] && dns_preset="isp"
	local wd_mode=$(conf_get watchdog)
	case "$wd_mode" in
		monitor|reconnect)
			grep -q "watchdog_tick" "$CRONTAB" 2>/dev/null || wd_mode="off"
			;;
		*) wd_mode="off" ;;
	esac
	local wd_log="" wd_halted=0
	[ -f "$WD_LOG_FILE" ] && wd_log=$(cat "$WD_LOG_FILE" 2>/dev/null)
	[ -f "$WD_HALT_FILE" ] && wd_halted=1

	local gs_en=0 gs_url="" gs_has_sec=0 gs_log="" gs_q=0 gs_inf=0
	if [ -f "$GSHEET_CONF" ]; then
		[ "$(awk -F'=' '$1=="enabled"{print $2; exit}' "$GSHEET_CONF")" = "1" ] && gs_en=1
		gs_url=$(awk -F'=' '$1=="url"{sub(/^[^=]*=/,""); print; exit}' "$GSHEET_CONF")
		[ -n "$(awk -F'=' '$1=="secret"{sub(/^[^=]*=/,""); print; exit}' "$GSHEET_CONF")" ] && gs_has_sec=1
	fi
	[ -f "$GSHEET_LOG" ] && gs_log=$(cat "$GSHEET_LOG" 2>/dev/null)
	[ -f "$GSHEET_QUEUE" ] && gs_q=$(wc -l < "$GSHEET_QUEUE" 2>/dev/null || echo 0)
	[ -f "$GSHEET_INFLIGHT" ] && gs_inf=$(wc -l < "$GSHEET_INFLIGHT" 2>/dev/null || echo 0)
	gs_q=$((gs_q + gs_inf))

	local wifi_cc=$(uci -q get wireless.wifi0.country)
	[ -z "$wifi_cc" ] && wifi_cc=$(uci -q show wireless | awk -F"'" '/\.country=/{print $2; exit}')
	[ -z "$wifi_cc" ] && wifi_cc="CN"

	local f_https=$(feat_get https); [ -z "$f_https" ] && f_https=0
	local f_logs=$(feat_get downloadlogs); [ -z "$f_logs" ] && f_logs=0
	local f_twt=$(feat_get twt); [ -z "$f_twt" ] && f_twt=0
	local f_mimo=$(feat_get wifi_mu_mimo); [ -z "$f_mimo" ] && f_mimo=0

	# 7. Traffic JSON
	local traffic_json='{}'
	[ "$scope" = "settings" ] || { [ -x "$TRAFFIC_SH" ] && traffic_json=$("$TRAFFIC_SH" json 2>/dev/null); }
	[ -z "$traffic_json" ] && traffic_json='{}'

	printf '{"ok":true,"sys":%s,' "$system_json"
	printf '"services":{"mihome":%s,"telemetry":%s,"isp_bloat":%s,"ota":%s,"plugincenter":%s,"mobile_accel":%s,"telnet":%s,"pppoe_server":%s,"smartcontroller":%s,"miot_wifi":%s,"upnp":%s,"igmpproxy":%s,"front_led":%s,"ssh":%s},' \
		"$st_mihome" "$st_telemetry" "$st_isp" "$st_ota" "$st_plugin" "$st_accel" "$st_telnet" "$st_pppoe" "$st_smart" "$st_miot" "$st_upnp" "$st_igmp" "$st_led" "$st_ssh"
	printf '"service_details":{"telemetry":{"boot":%s,"proc":null,"bind":null,"cron":null},"isp_bloat":{"boot":%s,"proc":%s,"bind":null,"cron":null},"ota":{"boot":%s,"proc":null,"bind":null,"cron":%s},"plugincenter":{"boot":%s,"proc":%s,"bind":null,"cron":null},"mobile_accel":{"boot":%s,"proc":null,"bind":null,"cron":%s},"telnet":{"boot":%s,"proc":%s,"bind":%s,"cron":null},"pppoe_server":{"boot":%s,"proc":%s,"bind":null,"cron":null},"smartcontroller":{"boot":%s,"proc":%s,"bind":null,"cron":%s},"miot_wifi":{"boot":%s,"proc":null,"bind":null,"cron":null},"upnp":{"boot":%s,"proc":%s,"bind":null,"cron":null},"igmpproxy":{"boot":%s,"proc":%s,"bind":null,"cron":null},"front_led":{"boot":%s,"proc":null,"bind":null,"cron":null},"ssh":{"boot":%s,"proc":%s,"bind":%s,"cron":null}},' \
		"$st_telemetry" "$st_isp" "$p_isp" "$b_ota" "$c_ota" "$st_plugin" "$p_plugin" "$b_accel" "$c_accel" "$st_telnet" "$p_telnet" "$bind_telnet" "$st_pppoe" "$p_pppoe" "$st_smart" "$p_smart" "$c_smart" "$st_miot" "$st_upnp" "$p_upnp" "$st_igmp" "$p_igmp" "$st_led" "$st_ssh" "$p_ssh" "$bind_ssh"
	printf '"tools":{"dns":"%s","watchdog":"%s","watchdog_halted":%s,"watchdog_log":"%s","wifi_country":"%s","gsheet":{"enabled":%s,"url":"%s","has_secret":%s,"queue":%s,"log":"%s"}},' \
		"$dns_preset" "$wd_mode" "$wd_halted" "$(json_escape "$wd_log")" "$wifi_cc" "$gs_en" "$(json_escape "$gs_url")" "$gs_has_sec" "${gs_q:-0}" "$(json_escape "$gs_log")"
	printf '"features":{"https":%s,"downloadlogs":%s,"twt":%s,"wifi_mu_mimo":%s},' \
		"$f_https" "$f_logs" "$f_twt" "$f_mimo"
	printf '"traffic":%s}\n' "$traffic_json"
}

case "$1" in
	status)               do_status ;;
	panel_system)         do_status system ;;
	panel_settings)       do_status settings ;;
	toggle_service|restore_service|apply_recommended|restore_services) do_service_action "$@" ;;
	set_dns)              do_set_dns "$2" ;;
	toggle_watchdog)      do_toggle_watchdog "$2" ;;
	clear_watchdog_error) do_clear_watchdog_error ;;
	watchdog_tick)        do_watchdog_tick ;;
	diag)                 do_diag "$2" "$3" ;;
	set_gsheet)           do_set_gsheet "$2" "$3" "$4" ;;
	test_gsheet)          do_test_gsheet ;;
	set_wifi_country)     do_set_wifi_country "$2" ;;
	toggle_feature)       do_toggle_feature "$2" "$3" ;;
	drop_cache)           do_drop_cache ;;
	apply_boot)           do_apply_boot ;;
	*)                    echo '{"ok":false,"err":"invalid command"}'; exit 1 ;;
esac
