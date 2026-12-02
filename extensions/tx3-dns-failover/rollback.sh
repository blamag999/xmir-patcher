#!/bin/sh
# Restore only the resolver option owned by this extension.
set -eu
[ "$(id -u)" = 0 ]
base=/opt/tx3-dns
init=/etc/init.d/tx3-dns
key='dhcp.@dnsmasq[0].resolvfile'
exec 9>/tmp/tx3-dns-install.lock
flock -n 9 || { echo 'Another install or rollback is active' >&2; exit 1; }
[ -f "$base/original-resolvfile" ]
old=$(cat "$base/original-resolvfile")
[ "$old" = /tmp/resolv.conf.auto ]
[ -z "$(uci changes dhcp)" ] || { echo 'Uncommitted DHCP changes; inspect before rollback' >&2; exit 1; }
current=$(uci get "$key")
case "$current" in
 /tmp/tx3-dns/resolv.conf) uci set "$key=$old"; uci commit dhcp;;
 /tmp/resolv.conf.auto) ;;
 *) echo 'Resolver option changed by another administrator; inspect manually' >&2; exit 1;;
esac
if [ -x "$init" ]; then "$init" stop; "$init" disable; fi
/etc/init.d/dnsmasq restart
cfg=$(grep -l '^resolv-file=' /var/etc/dnsmasq.conf* | head -n 1)
grep -qx 'resolv-file=/tmp/resolv.conf.auto' "$cfg"
rm -f "$init"
rm -rf "$base"
echo 'Original resolver restored; extension files removed; protected backup retained.'
