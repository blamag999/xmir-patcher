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


if [ ! -f /tmp/base.en.lmo ]; then
	return 1
fi

if [ ! -d $DIR_PATCH ]; then
	mkdir -p $DIR_PATCH
	chown root $DIR_PATCH
	chmod 0755 $DIR_PATCH
fi

CLEAN_INSTALL=0
if [ ! -d $DIR_BACKUP ]; then
	CLEAN_INSTALL=1
	mkdir -p $DIR_BACKUP
	MAIN_LANG=`uci get luci.main.lang`
	echo "$MAIN_LANG" > $DIR_BACKUP/main_lang
fi

if [ $CLEAN_INSTALL = 1 ]; then
	NEED_RESTORE_MNT=0
	if mount | grep -q " on $TARGET1_DIR" ; then
		umount -l $TARGET1_DIR
		NEED_RESTORE_MNT=1
	fi
	if grep -q "option CHANNEL 'stable'" $TARGET1_DIR/xiaoqiang_version ; then
		echo '1' > $DIR_BACKUP/fw_stable
	fi
	[ $NEED_RESTORE_MNT = 1 ] && mount --bind $MIRROR1_DIR $TARGET1_DIR
fi
if [ $CLEAN_INSTALL = 1 ]; then
	NEED_RESTORE_MNT=0
	if mount | grep -q " on $TARGET2_DIR" ; then
		umount -l $TARGET2_DIR
		NEED_RESTORE_MNT=1
	fi
	if [ -f $TARGET2_DIR/i18n/base.en.lmo ]; then
		# INT firmware may contain a file "base.en.lmo"
		echo "1" > $DIR_BACKUP/skip_base_en
	fi
	cp -f $TARGET2_DIR/view/web/inc/sysinfo.htm $DIR_BACKUP/
	[ -f $TARGET2_DIR/view/web/inc/header.htm ] && cp -f $TARGET2_DIR/view/web/inc/header.htm $DIR_BACKUP/
	cp -f $TARGET2_DIR/i18n/base.*.lmo $DIR_BACKUP/
	[ $NEED_RESTORE_MNT = 1 ] && mount --bind $MIRROR2_DIR $TARGET2_DIR
fi

if [ -f $DIR_BACKUP/skip_base_en ]; then
	# INT firmware may contain a file "base.en.lmo"
	rm -f /tmp/base.en.lmo
fi
[ ! -f /tmp/base.en.lmo ] || mv -f /tmp/base.en.lmo "$DIR_PATCH/"
mv -f /tmp/lang_patch.sh $DIR_PATCH/
chmod +x $DIR_PATCH/lang_patch.sh

if [ -d /tmp/custom_ui ]; then
	mkdir -p "$DIR_PATCH/custom_ui"
	mv -f /tmp/custom_ui/* "$DIR_PATCH/custom_ui/" 2>/dev/null
	rm -rf /tmp/custom_ui
	for req in custom_ctl.sh traffic_stat.sh pause_firewall.sh custom.htm custom.lua dhcp_reservation.lua; do
		if [ ! -f "$DIR_PATCH/custom_ui/$req" ]; then
			echo "ERROR: Missing required custom_ui file: $req" >&2
			exit 1
		fi
	done
	if ! chown -R root:root "$DIR_PATCH/custom_ui" || \
	   ! chmod 0755 "$DIR_PATCH/custom_ui" \
		"$DIR_PATCH/custom_ui/custom_ctl.sh" \
		"$DIR_PATCH/custom_ui/traffic_stat.sh" \
		"$DIR_PATCH/custom_ui/pause_firewall.sh" || \
	   ! chmod 0644 "$DIR_PATCH/custom_ui/custom.htm" "$DIR_PATCH/custom_ui/custom.lua" \
		"$DIR_PATCH/custom_ui/dhcp_reservation.lua"; then
		echo "ERROR: Failed to set permissions on $DIR_PATCH/custom_ui" >&2
		exit 1
	fi
	for req in custom_ctl.sh traffic_stat.sh pause_firewall.sh; do
		if [ ! -x "$DIR_PATCH/custom_ui/$req" ]; then
			echo "ERROR: Script is not executable: $DIR_PATCH/custom_ui/$req" >&2
			exit 1
		fi
	done
	for req in custom.htm custom.lua dhcp_reservation.lua; do
		if [ ! -r "$DIR_PATCH/custom_ui/$req" ] || [ -x "$DIR_PATCH/custom_ui/$req" ]; then
			echo "ERROR: Invalid permissions on $DIR_PATCH/custom_ui/$req" >&2
			exit 1
		fi
	done
	# Clean legacy Adblock Lite files from earlier versions on in-place upgrade
	if [ -f /tmp/dnsmasq.d/xmir_adblock.conf ] || [ -f /data/xmir_custom/adblock.conf ]; then
		rm -f /tmp/dnsmasq.d/xmir_adblock.conf /data/xmir_custom/adblock.conf
		/etc/init.d/dnsmasq restart >/dev/null 2>&1
	fi
	if [ -f /etc/crontabs/root ] && ! grep -q "traffic_stat.sh" /etc/crontabs/root; then
		echo "*/5 * * * * $DIR_PATCH/custom_ui/traffic_stat.sh tick >/dev/null 2>&1" >> /etc/crontabs/root
		/etc/init.d/cron reload >/dev/null 2>&1 || /etc/init.d/cron restart >/dev/null 2>&1
	fi
fi

INSTALL_METHOD=2
if [ ! -e "/usr/lib/os-release" ]; then
	# older routers
	INSTALL_METHOD=0
fi

FILE_PATCHED=0

if [ $INSTALL_METHOD = 0 ]; then
	FILE_PATCHED=1
	FILE_FOR_EDIT=/etc/init.d/boot
	NEW_CMD="\[ -f \/etc\/crontabs\/patches\/lang_patch.sh \] && sh \/etc\/crontabs\/patches\/lang_patch.sh"
	HAVE_PATCH=$(grep '/lang_patch.sh' $FILE_FOR_EDIT)
	if [ -z "$HAVE_PATCH" ]; then
		FILE_PATCHED=0
		UCI_CFG=$(grep 'apply_uci_config' $FILE_FOR_EDIT)
		if [ -n "$UCI_CFG" ]; then
			sed -i "/apply_uci_config$/i$NEW_CMD" $FILE_FOR_EDIT
			FILE_PATCHED=2
		fi
		UCI_DEF=$(grep 'uci_apply_defaults' $FILE_FOR_EDIT)
		if [ -n "$UCI_DEF" -a $FILE_PATCHED == 0 ]; then
			sed -i "/uci_apply_defaults$/i$NEW_CMD" $FILE_FOR_EDIT
			FILE_PATCHED=3
		fi
	fi
fi

if [ $INSTALL_METHOD = 1 ]; then
	FILE_FOR_EDIT=/etc/crontabs/root
	grep -v "/lang_patch.sh" $FILE_FOR_EDIT > $FILE_FOR_EDIT.new
	echo "*/1 * * * * $DIR_PATCH/lang_patch.sh >/dev/null 2>&1" >> $FILE_FOR_EDIT.new
	mv $FILE_FOR_EDIT.new $FILE_FOR_EDIT
	/etc/init.d/cron restart
	FILE_PATCHED=10
fi

if [ $INSTALL_METHOD = 2 ]; then
	uci set firewall.auto_lang_patch=include
	uci set firewall.auto_lang_patch.type='script'
	uci set firewall.auto_lang_patch.path="$DIR_PATCH/lang_patch.sh"
	uci set firewall.auto_lang_patch.enabled='1'
	uci commit firewall
	FILE_PATCHED=20
fi

# set main lang
uci set luci.main.lang=en
#uci commit luci

# forced run patch
rm -f $INST_FLAG_FN
$DIR_PATCH/lang_patch.sh

