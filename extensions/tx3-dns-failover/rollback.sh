#!/bin/sh
# Restore only the resolver option owned by this extension; never overwrite unrelated UCI edits.
set -eu
[ "$(id -u)" = 0 ]
base=/opt/tx3-dns
init=/etc/init.d/tx3-dns
key='dhcp.@dnsmasq[0].resolvfile'
[ -f "$base/original-resolvfile" ]
old=$(cat "$base/original-resolvfile")
[ "$old" = /tmp/resolv.conf.auto ]
[ -z "$(uci changes dhcp)" ] || { echo 'Uncommitted DHCP changes; inspect before rollback' >&2; exit 1; }
current=$(uci get "$key")
case "$current" in
 /tmp/tx3-dns/resolv.conf)
    uci set "$key=$old"
    uci commit dhcp;;
 /tmp/resolv.conf.auto) ;;
 *) echo 'Resolver option changed by another administrator; inspect manually' >&2; exit 1;;
esac
/etc/init.d/dnsmasq restart
grep -qx 'resolv-file=/tmp/resolv.conf.auto' /var/etc/dnsmasq.conf.cfg01411c
if [ -x "$init" ]; then
    "$init" stop
    "$init" disable
fi
rm -f "$init"
# Keep original inventory and rollback evidence. No removal of WAN-owned files.
echo 'Original resolver restored; extension disabled.'
