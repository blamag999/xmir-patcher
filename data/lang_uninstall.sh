#!/bin/sh

INST_FLAG_FN=/tmp/lang_patch.log

DIR_PATCH=/etc/crontabs/patches
DIR_BACKUP=$DIR_PATCH/lang_backup

TARGET1_DIR=/usr/share/xiaoqiang
MIRROR1_DIR=/tmp/_usr_share_xiaoqiang
SYNCOBJECT1=$MIRROR1_DIR.sync

TARGET2_DIR=/usr/lib/lua/luci
MIRROR2_DIR=/tmp/_usr_lib_lua_luci
SYNCOBJECT2=$MIRROR2_DIR.sync

# Keep the panel and its recovery command available if restoration fails.
if [ -d /data/xmir_custom/service-backup ]; then
	if [ ! -x "$DIR_PATCH/custom_ui/custom_ctl.sh" ] ||
	   ! "$DIR_PATCH/custom_ui/custom_ctl.sh" restore_services; then
		echo "Service restore failed. Retry restoration before uninstalling." >&2
		exit 1
	fi
fi

PAUSE_SCRIPT="$DIR_PATCH/custom_ui/pause_firewall.sh"
if [ -x "$PAUSE_SCRIPT" ]; then
	if ! "$PAUSE_SCRIPT" uninstall; then
		echo "Device pause cleanup failed. Retry before uninstalling." >&2
		exit 1
	fi
elif [ -e /data/xmir_custom/paused_macs.conf ] || uci -q get firewall.xmir_device_pause >/dev/null; then
	echo "Device pause helper is missing. Restore it before uninstalling." >&2
	exit 1
fi

if [ -d $DIR_BACKUP ]; then
	if [ -f $DIR_BACKUP/fw_stable ]; then
		sed -i "s/option CHANNEL 'release'/option CHANNEL 'stable'/g" /usr/share/xiaoqiang/xiaoqiang_version
	fi
	if [ -f $DIR_BACKUP/main_lang ]; then
		MAIN_LANG=`cat $DIR_BACKUP/main_lang`
		uci set luci.main.lang="$MAIN_LANG"
		uci commit luci
	fi
	cp -f $DIR_BACKUP/base.*.lmo /usr/lib/lua/luci/i18n/
	cp -f $DIR_BACKUP/sysinfo.htm /usr/lib/lua/luci/view/web/inc/
	[ -f $DIR_BACKUP/header.htm ] && cp -f $DIR_BACKUP/header.htm /usr/lib/lua/luci/view/web/inc/
fi

rm -f /usr/lib/lua/luci/controller/web/custom.lua
rm -f /usr/lib/lua/luci/view/web/custom.htm

if mount | grep -q " on /usr/lib/lua/xiaoqiang "; then
	umount -l /usr/lib/lua/xiaoqiang 2>/dev/null
	rm -rf /tmp/_usr_lib_lua_xiaoqiang
fi

if [ -f /etc/crontabs/root ] && grep -qE '/lang_patch\.sh|traffic_stat\.sh|watchdog_tick' /etc/crontabs/root ; then
	grep -vE '/lang_patch\.sh|traffic_stat\.sh|watchdog_tick' /etc/crontabs/root > /etc/crontabs/root.new
	mv /etc/crontabs/root.new /etc/crontabs/root
	/etc/init.d/cron restart
fi
uci delete firewall.auto_lang_patch
uci commit firewall

rm -rf $DIR_BACKUP
rm -rf $DIR_PATCH/custom_ui
rm -f $DIR_PATCH/lang_patch.sh
rm -f $DIR_PATCH/base.*.lmo
rm -f /etc/dnsmasq.d/xmir_dns.conf /etc/dnsmasq.d/xmir_privacy.conf /tmp/dnsmasq.d/xmir_adblock.conf /tmp/dnsmasq.d/xmir_dns.conf /tmp/dnsmasq.d/xmir_privacy.conf
rm -f $INST_FLAG_FN
rm -f $SYNCOBJECT1
rm -f $SYNCOBJECT2

/etc/init.d/dnsmasq restart >/dev/null 2>&1
luci-reload
rm -f /tmp/luci-indexcache
luci-reload

