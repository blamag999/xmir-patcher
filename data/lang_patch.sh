#!/bin/sh

INST_FLAG_FN=/tmp/lang_patch.log

[ -e "$INST_FLAG_FN" ] && return 0

DIR_PATCH=/etc/crontabs/patches
DIR_BACKUP=$DIR_PATCH/lang_backup

TARGET1_DIR=/usr/share/xiaoqiang
MIRROR1_DIR=/tmp/_usr_share_xiaoqiang
SYNCOBJECT1=$MIRROR1_DIR.sync

TARGET2_DIR=/usr/lib/lua/luci
MIRROR2_DIR=/tmp/_usr_lib_lua_luci
SYNCOBJECT2=$MIRROR2_DIR.sync


if [ ! -f "$DIR_PATCH/base.en.lmo" ] && [ ! -f "$TARGET2_DIR/i18n/base.en.lmo" ]; then
	return 0
fi

for i in $(seq 1 45); do
	mkdir $SYNCOBJECT1 &> /dev/null && break
	sleep 1
done
if ! mount | grep -q " on $TARGET1_DIR" ; then
	mkdir -p $MIRROR1_DIR
	cp -rf $TARGET1_DIR/* $MIRROR1_DIR/
	mount --bind $MIRROR1_DIR $TARGET1_DIR
fi
if ! mount | grep -q " on $TARGET1_DIR" ; then
	rm -rf $SYNCOBJECT1
	return 1  # error
fi
if [ ! -f $MIRROR1_DIR/xiaoqiang_version ]; then
	rm -rf $SYNCOBJECT1
	return 1  # error
fi

# unlock change luci.main.lang
sed -i "s/option CHANNEL 'stable'/option CHANNEL 'release'/g" $TARGET1_DIR/xiaoqiang_version

rm -rf $SYNCOBJECT1


for i in $(seq 1 45); do
	mkdir $SYNCOBJECT2 &> /dev/null && break
	sleep 1
done
if ! mount | grep -q " on $TARGET2_DIR" ; then
	mkdir -p $MIRROR2_DIR
	cp -rf $TARGET2_DIR/* $MIRROR2_DIR/
	mount --bind $MIRROR2_DIR $TARGET2_DIR
fi
if ! mount | grep -q " on $TARGET2_DIR" ; then
	rm -rf $SYNCOBJECT2
	return 1  # error
fi
if [ ! -f $MIRROR2_DIR/i18n.lua ]; then
	rm -rf $SYNCOBJECT2
	return 1  # error
fi

[ ! -f "$DIR_PATCH/base.en.lmo" ] || cp -f "$DIR_PATCH/base.en.lmo" /usr/lib/lua/luci/i18n/

# unlock WEB lang menu
sed -i 's/ and features\["system"\]\["i18n"\] == "1" //' /usr/lib/lua/luci/view/web/inc/sysinfo.htm

# wrap hardcoded Chinese UI strings in <%:...%> so base.en.lmo translates them
WEB_DIR=/usr/lib/lua/luci/view/web
for f in "$WEB_DIR/apsetting/roam.htm" "$WEB_DIR/setting/upnp.htm"; do
	[ -f "$f" ] && sed -i \
		-e 's/<h3>漫游<\/h3>/<h3><%:漫游%><\/h3>/g' \
		-e 's/>\*拒绝阈值：路由器检测到移动设备信号强度小于此值时，拒绝设备接入路由器;</><%:*拒绝阈值：路由器检测到移动设备信号强度小于此值时，拒绝设备接入路由器;%></g' \
		-e 's/>踢除阈值：路由器检测到移动设备信号强度小于此值时，将强制已上线的设备下线;</><%:踢除阈值：路由器检测到移动设备信号强度小于此值时，将强制已上线的设备下线;%></g' \
		-e 's/>设置”拒绝阈值”和”踢除阈值”，可引导弱信号设备漫游，”拒绝阈值”通常比”踢除阈值”高3-5dBm，适用于以下三种场景：</><%:设置”拒绝阈值”和”踢除阈值”，可引导弱信号设备漫游，”拒绝阈值”通常比”踢除阈值”高3-5dBm，适用于以下三种场景：%></g' \
		-e 's/>1\.家中有多台路由器时，将弱信号接入设备引导到信号较好的路由器，达到良好上线体验;</><%:1.家中有多台路由器时，将弱信号接入设备引导到信号较好的路由器，达到良好上线体验;%></g' \
		-e 's/> 2\.家中有单台路由器时，接入设备在某些位置因为Wi-Fi信号太弱而上网体验差，引导设备切换到3G\/4G以保证上网体验;</><%: 2.家中有单台路由器时，接入设备在某些位置因为Wi-Fi信号太弱而上网体验差，引导设备切换到3G\/4G以保证上网体验;%></g' \
		-e 's/>3\.路由器上接入用户较多时，踢除弱信号接入设备，减轻路由器压力，让信号好的设备有更好上网体验;</><%:3.路由器上接入用户较多时，踢除弱信号接入设备，减轻路由器压力，让信号好的设备有更好上网体验;%></g' \
		-e 's/>警告：开启此功能后，可能会导致某些设备无法接入路由器，影响用户的正常上网体验，建议非专业人士请勿开启。</><%:警告：开启此功能后，可能会导致某些设备无法接入路由器，影响用户的正常上网体验，建议非专业人士请勿开启。%></g' \
		-e 's/>dBm(取值范围-95~-65)</><%:dBm(取值范围-95~-65)%></g' \
		-e 's/>dBm(取值范围-100~-70)</><%:dBm(取值范围-100~-70)%></g' \
		-e 's/>dBm(取值范围-85~-55)</><%:dBm(取值范围-85~-55)%></g' \
		-e 's/>dBm(取值范围-90~-60)</><%:dBm(取值范围-90~-60)%></g' "$f"
done

[ -f "$WEB_DIR/setting/wan.htm" ] && sed -i \
	-e 's/>选填</><%:选填%></g' \
	-e 's/>WAN IPv6地址前缀长度默认为128位</><%:WAN IPv6地址前缀长度默认为128位%></g' \
	-e 's/>LAN IPv6前缀需要以::结尾</><%:LAN IPv6前缀需要以::结尾%></g' \
	-e 's/>适用于没有给路由分配IPv6前缀的上网环境，例如：上级光猫拨号</><%:适用于没有给路由分配IPv6前缀的上网环境，例如：上级光猫拨号%></g' \
	-e 's/>Ipv6透传</><%:Ipv6透传%></g' \
	-e 's/<\/span>静态IPv6<\/li>/<\/span><%:静态IPv6%><\/li>/g' \
	-e "s/'静态IPv6'/'<%:静态IPv6%>'/g" "$WEB_DIR/setting/wan.htm"

[ -f "$WEB_DIR/setting/wifi.htm" ] && sed -i \
	-e "s/'成功开启多终端接入优先'/'<%:成功开启多终端接入优先%>'/g" \
	-e "s/'开启多终端接入优先失败'/'<%:开启多终端接入优先失败%>'/g" \
	-e "s/'成功关闭多终端接入优先'/'<%:成功关闭多终端接入优先%>'/g" \
	-e "s/'关闭多终端接入优先失败'/'<%:关闭多终端接入优先失败%>'/g" "$WEB_DIR/setting/wifi.htm"

[ -f "$WEB_DIR/setting/qos.htm" ] && sed -i \
	-e "s/'无限制'/'<%:无限制%>'/g" "$WEB_DIR/setting/qos.htm"

[ -f "$WEB_DIR/setting/safe.htm" ] && sed -i \
	-e 's/"添加失败，Mesh路由不能添加到黑名单"/"<%:添加失败，Mesh路由不能添加到黑名单%>"/g' "$WEB_DIR/setting/safe.htm"

[ -f "$WEB_DIR/setting/upgrade_manual.htm" ] && sed -i \
	-e "s/'升级固件'/'<%:升级固件%>'/g" \
	-e "s/'路由器固件升级中，请耐心等待\.\.\.'/'<%:路由器固件升级中，请耐心等待...%>'/g" \
	-e "s/'文件上传中\.\.\.'/'<%:文件上传中...%>'/g" \
	-e "s/'上传并安装固件'/'<%:上传并安装固件%>'/g" \
	-e "s/'你未选择文件，请重新选择'/'<%:你未选择文件，请重新选择%>'/g" \
	-e "s/'文件格式错误，请重新选择'/'<%:文件格式错误，请重新选择%>'/g" \
	-e "s/'系统错误，请重试。'/'<%:系统错误，请重试。%>'/g" "$WEB_DIR/setting/upgrade_manual.htm"

[ -f "$WEB_DIR/inc/upgrade.js.htm" ] && sed -i \
	-e "s/'正在安装固件， <span style=\"color:red\">请不要切断路由器电源<\/span>'/'<%:正在安装固件， %><span style=\"color:red\"><%:请不要切断路由器电源%><\/span>'/g" \
	-e "s/'没有磁盘空间'/'<%:没有磁盘空间%>'/g" \
	-e "s/'下载失败'/'<%:下载失败%>'/g" \
	-e "s/'升级包校验失败'/'<%:升级包校验失败%>'/g" \
	-e "s/'刷写失败'/'<%:刷写失败%>'/g" \
	-e "s/'升级失败，请重试'/'<%:升级失败，请重试%>'/g" "$WEB_DIR/inc/upgrade.js.htm"

[ -f "$WEB_DIR/inc/sysinfo.js.htm" ] && sed -i \
	-e 's/<span>执行一次<\/span>/<span><%:执行一次%><\/span>/g' \
	-e 's/<span>每天<\/span>/<span><%:每天%><\/span>/g' \
	-e 's/<span>周一至周五<\/span>/<span><%:周一至周五%><\/span>/g' \
	-e 's/<span class="info">自定义<\/span>/<span class="info"><%:自定义%><\/span>/g' \
	-e 's/<span>星期一<\/span>/<span><%:星期一%><\/span>/g' \
	-e 's/<span>星期二<\/span>/<span><%:星期二%><\/span>/g' \
	-e 's/<span>星期三<\/span>/<span><%:星期三%><\/span>/g' \
	-e 's/<span>星期四<\/span>/<span><%:星期四%><\/span>/g' \
	-e 's/<span>星期五<\/span>/<span><%:星期五%><\/span>/g' \
	-e 's/<span>星期六<\/span>/<span><%:星期六%><\/span>/g' \
	-e 's/<span>星期日<\/span>/<span><%:星期日%><\/span>/g' \
	-e 's/>取消<\/button>>/><%:取消%><\/button>>/g' \
	-e 's/>取消<\/button>/> <%:取消%> <\/button>/g' \
	-e 's/>确定<\/button>/> <%:确定%> <\/button>/g' "$WEB_DIR/inc/sysinfo.js.htm"

[ -f "$WEB_DIR/index.htm" ] && sed -i \
	-e "s/'拨号成功'/'<%:拨号成功%>'/g" \
	-e "s/href=\"#\">断开<\/a>/href=\"#\"><%:断开%><\/a>/g" "$WEB_DIR/index.htm"

[ -f "$WEB_DIR/apindex.htm" ] && sed -i \
	-e 's/>Wi-Fi名称</><%:Wi-Fi名称%></g' \
	-e 's/>Wi-Fi密码：/><%:Wi-Fi密码：%>/g' \
	-e 's/>连接设备数量 --</><%:连接设备数量 --%></g' \
	-e 's/>设置<\/a>/><%:设置%><\/a>/g' \
	-e "s/'Wi-Fi名称：'/'<%:Wi-Fi名称：%>'/g" \
	-e "s/'Wi-Fi密码: 未设置'/'<%:Wi-Fi密码: 未设置%>'/g" \
	-e "s/'连接设备数量：'/'<%:连接设备数量：%>'/g" "$WEB_DIR/apindex.htm"

for f in "$WEB_DIR/etopograph.htm" "$WEB_DIR/m-etopograph.htm"; do
	[ -f "$f" ] && sed -i \
		-e 's/>正在加载中\.\.\.</><%:正在加载中...%></g' \
		-e 's/>互联网</><%:互联网%></g' "$f"
done

for f in "$WEB_DIR/moblie/wifi.htm" "$WEB_DIR/moblie/wifi-advance.htm"; do
	[ -f "$f" ] && sed -i \
		-e 's/<span>快捷设置<\/span>/<span><%:快捷设置%><\/span>/g' \
		-e 's/<span>高级设置<\/span>/<span><%:高级设置%><\/span>/g' \
		-e 's/<span>同时修改<\/span>/<span><%:同时修改%><\/span>/g' \
		-e 's/<h3>WPS连接<\/h3>/<h3><%:WPS连接%><\/h3>/g' \
		-e 's/>WPS连接<\/a>/><%:WPS连接%><\/a>/g' \
		-e 's/>等待设备接入</><%:等待设备接入%></g' \
		-e 's/>2分钟后自动关闭</><%:2分钟后自动关闭%></g' "$f"
done

# install Custom Panel controller, view, and nav tab (RAM overlay)
if [ -d "$DIR_PATCH/custom_ui" ]; then
	if [ -f "$DIR_PATCH/custom_ui/custom.lua" ]; then
		cp -f "$DIR_PATCH/custom_ui/custom.lua" /usr/lib/lua/luci/controller/web/custom.lua
		chmod 0644 /usr/lib/lua/luci/controller/web/custom.lua
	fi
	if [ -f "$DIR_PATCH/custom_ui/custom.htm" ]; then
		cp -f "$DIR_PATCH/custom_ui/custom.htm" /usr/lib/lua/luci/view/web/custom.htm
		chmod 0644 /usr/lib/lua/luci/view/web/custom.htm
	fi
	HEADER_HTM="/usr/lib/lua/luci/view/web/inc/header.htm"
	# Update an already installed tab's label without changing its route or installer.
	if [ -f "$HEADER_HTM" ]; then
		sed -i 's|>Custom Panel</a>|>CR8806 Control Center</a>|g' "$HEADER_HTM"
	fi
	if [ -f "$HEADER_HTM" ] && ! grep -q 'web", "custom"' "$HEADER_HTM"; then
		sed -i 's|<li <%if string\.find(REQUEST_URI, "/prosetting") then%>class="active"<%end%>><a href="<%=luci\.dispatcher\.build_url("web","prosetting","qos")%>"><%:高级设置%></a></li>|& <li <%if string.find(REQUEST_URI, "/custom") then%>class="active"<%end%>><a href="<%=luci.dispatcher.build_url("web", "custom")%>">CR8806 Control Center</a></li>|' "$HEADER_HTM"
	fi
fi

rm -rf $SYNCOBJECT2


echo "lang patched" > $INST_FLAG_FN

MAIN_LANG=$( uci -q get luci.main.lang )
[ "$MAIN_LANG" == "" ] && uci set luci.main.lang=en
# English-only added locale; do not remove stock ROM language dictionaries.
# Existing Russian locale settings, if installed previously, remain intact.
uci set luci.languages.en=English
uci commit luci

# apply saved custom panel settings (adblock, LED, XQFeatures overlay, traffic tick)
if [ -x "$DIR_PATCH/custom_ui/custom_ctl.sh" ]; then
	"$DIR_PATCH/custom_ui/custom_ctl.sh" apply_boot >/dev/null 2>&1
fi

# reload luci
luci-reload
rm -f /tmp/luci-indexcache
luci-reload

