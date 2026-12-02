#!/bin/sh
# Explicit operator-present candidate installation. Never called by existing updater.
set -eu
umask 077
[ "$(id -u)" = 0 ] && [ "$#" = 1 ] && [ "$1" = --activate ] || {
    echo 'Usage: sh install.sh --activate' >&2; exit 2;
}
cd "$(dirname "$0")"
key='dhcp.@dnsmasq[0].resolvfile'
base=/opt/tx3-dns
init=/etc/init.d/tx3-dns
[ ! -e "$base" ] && [ ! -L "$base" ] && [ ! -e "$init" ] && [ ! -L "$init" ]
[ -z "$(uci changes dhcp)" ]
[ "$(uci get "$key")" = /tmp/resolv.conf.auto ]
[ -s /tmp/resolv.conf.auto ]
for c in uci flock timeout nc hexdump awk mktemp cmp procd nslookup; do command -v "$c" >/dev/null; done
dnsmasq --version | grep -q 'version 2.80'
cfg=/var/etc/dnsmasq.conf.cfg01411c
grep -qx 'resolv-file=/tmp/resolv.conf.auto' "$cfg"
if grep -qxE 'no-poll|no-resolv' "$cfg"; then exit 1; fi
[ "$(sed -n 's/^START=//p' /etc/init.d/dnsmasq)" = 19 ]
[ "$(printf '\\022\\064' | hexdump -v -e '1/1 "%u "')" = "18 52 " ]
exec 9>/tmp/tx3-dns-install.lock
flock -n 9
created=0
changed=0
rollback() {
    rc=$?
    trap - EXIT
    if [ "$rc" -ne 0 ]; then
        if [ "$changed" = 1 ]; then
            sh "$base/rollback.sh" || {
                echo 'Rollback incomplete; retain files for manual recovery.' >&2; exit "$rc";
            }
        elif [ "$created" = 1 ]; then
            rm -f "$init"
            rm -rf "$base"
        fi
    fi
    exit "$rc"
}
trap rollback EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
mkdir -m 755 "$base"
created=1
for f in state.sh render-resolvers.sh apply.sh probe.sh controller.sh guard.sh rollback.sh; do
    cp "$f" "$base/$f"
    chmod 700 "$base/$f"
done
printf '%s\n' "$(uci get "$key")" >"$base/original-resolvfile"
cp tx3-dns "$init"
chmod 755 "$init"
# Test fallback and primary reachability before any dnsmasq changes.
sh "$base/apply.sh" fallback
timeout -t 2 nslookup example.com 94.140.14.14 >/dev/null
timeout -t 2 nslookup example.com 94.140.15.15 >/dev/null
sh "$base/probe.sh"
# Boot order is an explicit UAT gate. Initial resolver must exist before dnsmasq starts.
changed=1
"$init" enable
uci set "$key=/tmp/tx3-dns/resolv.conf"
uci commit dhcp
/etc/init.d/dnsmasq restart
grep -qx 'resolv-file=/tmp/tx3-dns/resolv.conf' "$cfg"
"$init" start
timeout -t 4 nslookup example.com 192.168.31.1
echo 'Candidate activated. Complete UAT including cold reboot; rollback if any gate fails.'
