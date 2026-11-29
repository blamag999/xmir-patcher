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

svc_set() {
	local svc="$1" mode="$2"
	[ -x "/etc/init.d/$svc" ] || return 0
	if [ "$mode" = "off" ]; then
		/etc/init.d/"$svc" stop >/dev/null 2>&1
		/etc/init.d/"$svc" disable >/dev/null 2>&1
	else
		/etc/init.d/"$svc" enable >/dev/null 2>&1
		/etc/init.d/"$svc" start >/dev/null 2>&1
	fi
}

cron_toggle_pattern() {
	local pat="$1" mode="$2"
	local cf="/etc/crontabs/root"
	[ -f "$cf" ] || return 0
	if [ "$mode" = "off" ]; then
		sed -i "/${pat}/s/^[^#]/#&/" "$cf" 2>/dev/null
	else
		sed -i "/${pat}/s/^#//" "$cf" 2>/dev/null
	fi
	/etc/init.d/cron reload >/dev/null 2>&1 || /etc/init.d/cron restart >/dev/null 2>&1
}

# Toggle allowlisted services / bloatware (on = service enabled, off = service disabled/blocked)
do_toggle_service() {
	local name="$1" mode="$2"
	[ "$mode" = "on" ] || [ "$mode" = "off" ] || { echo '{"ok":false,"err":"invalid mode"}'; return 1; }

	case "$name" in
		telemetry)
			svc_set milog "$mode"
			if [ "$mode" = "off" ]; then
				cat <<'EOF' > "$BLK_CONF"
address=/log.miwifi.com/0.0.0.0
address=/s.miwifi.com/0.0.0.0
address=/tracking.miui.com/0.0.0.0
address=/data.mistat.xiaomi.com/0.0.0.0
EOF
				uci -q set security.common.malicious_url_firewall='0'
				uci -q commit security
			else
				rm -f "$BLK_CONF"
			fi
			/etc/init.d/dnsmasq restart >/dev/null 2>&1
			;;
		isp_bloat)
			svc_set CuInformLoad "$mode"
			svc_set wolink "$mode"
			svc_set elink "$mode"
			if [ "$mode" = "off" ]; then
				killall CuInformLoader wolink elink 2>/dev/null
			fi
			;;
		ota)
			svc_set cron_fixup "$mode"
			if [ "$mode" = "off" ]; then
				uci -q set otapred.settings.enabled='0'
				uci -q set otapred.settings.auto='0'
				uci -q commit otapred
				cron_toggle_pattern "otapredownload" off
			else
				uci -q set otapred.settings.enabled='1'
				uci -q commit otapred
				cron_toggle_pattern "otapredownload" on
			fi
			;;
		plugincenter)
			svc_set plugincenter "$mode"
			svc_set plugin_start_script.sh "$mode"
			[ "$mode" = "off" ] && killall plugincenter 2>/dev/null
			;;
		mobile_accel)
			svc_set mobile_accel "$mode"
			cron_toggle_pattern "mobile_accel\.sh" "$mode"
			;;
		telnet)
			svc_set telnet "$mode"
			[ "$mode" = "off" ] && killall telnetd 2>/dev/null
			;;
		pppoe_server)
			svc_set pppoe-server "$mode"
			[ "$mode" = "off" ] && killall pppoe-server 2>/dev/null
			;;
		smartcontroller)
			svc_set smartcontroller "$mode"
			cron_toggle_pattern "startscene_crontab\.lua" "$mode"
			[ "$mode" = "off" ] && killall smartcontroller 2>/dev/null
			;;
		miot_wifi)
			local sec=""
			for s in $(uci -q show wireless | awk -F'.' '/=wifi-iface/{print $2}' | awk -F'=' '{print $1}'); do
				local ifn=$(uci -q get "wireless.${s}.ifname")
				local net=$(uci -q get "wireless.${s}.network")
				if [ "$ifn" = "wl13" ] || [ "$net" = "miot" ]; then
					sec="$s"
					break
				fi
			done
			if [ -n "$sec" ]; then
				if [ "$mode" = "off" ]; then
					uci -q set "wireless.${sec}.disabled=1"
					ifconfig wl13 down 2>/dev/null
				else
					uci -q set "wireless.${sec}.disabled=0"
					ifconfig wl13 up 2>/dev/null
				fi
				uci -q commit wireless
			fi
			;;
		upnp)
			svc_set miniupnpd "$mode"
			if [ "$mode" = "off" ]; then
				uci -q set upnpd.config.enable_upnp='0'
			else
				uci -q set upnpd.config.enable_upnp='1'
			fi
			uci -q commit upnpd
			;;
		igmpproxy)
			svc_set igmpproxy "$mode"
			;;
		front_led)
			if [ "$mode" = "off" ]; then
				xqled sys_off >/dev/null 2>&1 || true
				for f in /sys/class/leds/*/brightness; do
					[ -w "$f" ] && echo 0 > "$f" 2>/dev/null
				done
			else
				xqled sys_ok >/dev/null 2>&1 || true
			fi
			;;
		ssh)
			svc_set dropbear "$mode"
			;;
		*)
			echo '{"ok":false,"err":"unknown service"}'
			return 1
			;;
	esac

	conf_set "svc_${name}" "$mode"
	echo '{"ok":true}'
}

do_apply_recommended() {
	for s in telemetry isp_bloat ota plugincenter mobile_accel telnet pppoe_server; do
		do_toggle_service "$s" off >/dev/null
	done
	echo '{"ok":true}'
}

do_set_dns() {
	local preset="$1"
	case "$preset" in
		isp)
			rm -f "$DNS_CONF"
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
			echo '{"ok":false,"err":"invalid dns preset"}'
			return 1
			;;
	esac
	conf_set "dns_preset" "$preset"
	/etc/init.d/dnsmasq restart >/dev/null 2>&1
	echo '{"ok":true}'
}

do_toggle_adblock() {
	local action="$1"
	if [ "$action" = "off" ]; then
		rm -f "$ADB_CONF" "$DATA_DIR/adblock.conf"
		conf_set "adblock" "off"
		/etc/init.d/dnsmasq restart >/dev/null 2>&1
		echo '{"ok":true,"count":0}'
		return 0
	fi

	# Safety RAM check: require > 45MB MemAvailable (or MemFree+Cached)
	local avail_kb=$(awk '/MemAvailable:/{print $2}' /proc/meminfo 2>/dev/null)
	if [ -z "$avail_kb" ]; then
		avail_kb=$(awk '/MemFree:|Cached:|Buffers:/{s+=$2} END{print s+0}' /proc/meminfo 2>/dev/null)
	fi
	if [ "${avail_kb:-0}" -lt 46080 ]; then
		echo '{"ok":false,"err":"Low free RAM (<45MB), Adblock skipped for stability"}'
		return 1
	fi

	local tmp_raw="/tmp/xmir_adblock.raw"
	local tmp_conf="/tmp/xmir_adblock.new"
	# Lightweight adaway hosts (~6,000-8,000 domains), hard-capped at 15,000 lines for 256MB RAM
	if ! curl -fsSL --connect-timeout 8 --max-time 20 "https://adaway.org/hosts.txt" -o "$tmp_raw" 2>/dev/null; then
		if [ -f "$DATA_DIR/adblock.conf" ] && [ "$action" = "on" ]; then
			cp -f "$DATA_DIR/adblock.conf" "$ADB_CONF"
			conf_set "adblock" "on"
			/etc/init.d/dnsmasq restart >/dev/null 2>&1
			local cnt=$(wc -l < "$ADB_CONF" 2>/dev/null || echo 0)
			echo "{\"ok\":true,\"count\":${cnt:-0},\"cached\":true}"
			return 0
		fi
		rm -f "$tmp_raw"
		echo '{"ok":false,"err":"Failed to download Adblock list (check Internet)"}'
		return 1
	fi

	awk '/^(0\.0\.0\.0|127\.0\.0\.1)[[:space:]]+/ {
		d=$2;
		gsub(/\r/, "", d);
		if (d != "" && d != "localhost" && d != "localhost.localdomain" && d !~ /miwifi\.com$/ && d !~ /xiaomi\.com$/) {
			print "address=/" d "/0.0.0.0";
		}
	}' "$tmp_raw" | sort -u | head -n 15000 > "$tmp_conf"
	rm -f "$tmp_raw"

	local cnt=$(wc -l < "$tmp_conf" 2>/dev/null || echo 0)
	if [ "${cnt:-0}" -lt 100 ]; then
		rm -f "$tmp_conf"
		echo '{"ok":false,"err":"Downloaded list is empty"}'
		return 1
	fi

	mv -f "$tmp_conf" "$ADB_CONF"
	cp -f "$ADB_CONF" "$DATA_DIR/adblock.conf" 2>/dev/null
	if ! reload_dnsmasq_safe; then
		rm -f "$ADB_CONF" "$DATA_DIR/adblock.conf"
		/etc/init.d/dnsmasq restart >/dev/null 2>&1
		echo '{"ok":false,"err":"dnsmasq test failed, rolled back"}'
		return 1
	fi
	conf_set "adblock" "on"
	echo "{\"ok\":true,\"count\":${cnt}}"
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
	local adb=$(conf_get adblock)
	if [ "$adb" = "on" ] && [ -f "$DATA_DIR/adblock.conf" ]; then
		cp -f "$DATA_DIR/adblock.conf" "$ADB_CONF"
	fi
	local led=$(conf_get svc_front_led)
	if [ "$led" = "off" ]; then
		do_toggle_service front_led off >/dev/null 2>&1
	fi
	apply_xqfeatures_overlay >/dev/null 2>&1
	[ -x "$TRAFFIC_SH" ] && "$TRAFFIC_SH" tick >/dev/null 2>&1
}

do_status() {
	# 1. CPU % (0.2s sample from /proc/stat)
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

	# 5. Services status (1 = ON/enabled, 0 = OFF/blocked)
	local st_telemetry=1
	[ -f "$BLK_CONF" ] && [ "$(is_svc_enabled milog)" = "0" ] && st_telemetry=0
	local st_isp=0
	( [ "$(is_svc_enabled CuInformLoad)" = "1" ] || [ "$(is_svc_enabled wolink)" = "1" ] || [ "$(is_svc_enabled elink)" = "1" ] ) && st_isp=1
	local st_ota=0
	( [ "$(uci -q get otapred.settings.enabled)" = "1" ] || grep -q "^[^#].*otapredownload" /etc/crontabs/root 2>/dev/null ) && st_ota=1
	local st_plugin=$(is_svc_enabled plugincenter)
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

	# 6. Extra tools
	local dns_preset=$(conf_get dns_preset)
	[ -z "$dns_preset" ] && dns_preset="isp"
	local adb_on=0 adb_cnt=0
	if [ -f "$ADB_CONF" ]; then
		adb_on=1
		adb_cnt=$(wc -l < "$ADB_CONF" 2>/dev/null || echo 0)
	fi
	local wifi_cc=$(uci -q get wireless.wifi0.country)
	[ -z "$wifi_cc" ] && wifi_cc=$(uci -q show wireless | awk -F"'" '/\.country=/{print $2; exit}')
	[ -z "$wifi_cc" ] && wifi_cc="CN"

	local f_https=$(feat_get https); [ -z "$f_https" ] && f_https=0
	local f_logs=$(feat_get downloadlogs); [ -z "$f_logs" ] && f_logs=0
	local f_twt=$(feat_get twt); [ -z "$f_twt" ] && f_twt=0
	local f_mimo=$(feat_get wifi_mu_mimo); [ -z "$f_mimo" ] && f_mimo=0

	# 7. Traffic JSON
	local traffic_json='{}'
	[ -x "$TRAFFIC_SH" ] && traffic_json=$("$TRAFFIC_SH" json 2>/dev/null)
	[ -z "$traffic_json" ] && traffic_json='{}'

	# 8. LAN clients for Wake-on-LAN
	local clients_json="["
	local first=1
	if [ -f /tmp/dhcp.leases ]; then
		while read -r _ mac ip host _; do
			[ -z "$mac" ] && continue
			host=$(echo "$host" | tr -cd 'A-Za-z0-9._ -')
			[ -z "$host" ] && host="Unknown"
			[ "$first" = "0" ] && clients_json="${clients_json},"
			clients_json="${clients_json}{\"mac\":\"${mac}\",\"ip\":\"${ip}\",\"name\":\"${host}\"}"
			first=0
		done < /tmp/dhcp.leases
	fi
	clients_json="${clients_json}]"

	printf '{"ok":true,"sys":{"cpu":%s,"load":"%s","uptime":%s,"mem_total":%s,"mem_used":%s,"mem_cached":%s,"mem_free":%s,"temp":"%s","nss":%s},' \
		"${cpu_pct:-0}" "$loadavg" "${uptime_s:-0}" "$mem_total" "$mem_used" "$mem_cached" "$mem_free" "$temp_c" "$nss_on"
	printf '"services":{"mihome":%s,"telemetry":%s,"isp_bloat":%s,"ota":%s,"plugincenter":%s,"mobile_accel":%s,"telnet":%s,"pppoe_server":%s,"smartcontroller":%s,"miot_wifi":%s,"upnp":%s,"igmpproxy":%s,"front_led":%s,"ssh":%s},' \
		"$st_mihome" "$st_telemetry" "$st_isp" "$st_ota" "$st_plugin" "$st_accel" "$st_telnet" "$st_pppoe" "$st_smart" "$st_miot" "$st_upnp" "$st_igmp" "$st_led" "$st_ssh"
	printf '"tools":{"dns":"%s","adblock":%s,"adblock_count":%s,"wifi_country":"%s"},' \
		"$dns_preset" "$adb_on" "$adb_cnt" "$wifi_cc"
	printf '"features":{"https":%s,"downloadlogs":%s,"twt":%s,"wifi_mu_mimo":%s},' \
		"$f_https" "$f_logs" "$f_twt" "$f_mimo"
	printf '"traffic":%s,"clients":%s}\n' "$traffic_json" "$clients_json"
}

case "$1" in
	status)            do_status ;;
	toggle_service)    do_toggle_service "$2" "$3" ;;
	apply_recommended) do_apply_recommended ;;
	set_dns)           do_set_dns "$2" ;;
	toggle_adblock)    do_toggle_adblock "$2" ;;
	set_wifi_country)  do_set_wifi_country "$2" ;;
	toggle_feature)    do_toggle_feature "$2" "$3" ;;
	drop_cache)        do_drop_cache ;;
	apply_boot)        do_apply_boot ;;
	*)                 echo '{"ok":false,"err":"invalid command"}'; exit 1 ;;
esac
