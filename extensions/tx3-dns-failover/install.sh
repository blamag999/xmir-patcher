#!/bin/sh
# Operator-present fresh install or in-place upgrade. Never called by an updater.
set -eu
umask 077
[ "$(id -u)" = 0 ] && [ "$#" = 1 ] && [ "$1" = --activate ] || {
    echo 'Usage: sh install.sh --activate' >&2; exit 2;
}
cd "$(dirname "$0")"
key='dhcp.@dnsmasq[0].resolvfile'
base=/opt/tx3-dns
init=/etc/init.d/tx3-dns
backup=/opt/tx3-dns-backup
stage=/opt/tx3-dns.new
files='state.sh render-resolvers.sh apply.sh probe.sh controller.sh guard.sh rollback.sh'

[ -z "$(uci changes dhcp)" ]
for c in uci flock timeout nc hexdump awk mktemp cmp procd dnsmasq ubus; do command -v "$c" >/dev/null; done
dnsmasq --version | grep -q 'version 2.80'
[ "$(sed -n 's/^START=//p' /etc/init.d/dnsmasq)" = 19 ]
[ "$(printf '\022\064' | hexdump -v -e '1/1 "%u "')" = '18 52 ' ]
cfg=$(grep -l '^resolv-file=' /var/etc/dnsmasq.conf* | head -n 1)
[ -n "$cfg" ] && [ -f "$cfg" ]
if grep -qxE 'no-poll|no-resolv' "$cfg"; then exit 1; fi

exec 9>/tmp/tx3-dns-install.lock
flock -n 9 || { echo 'Another install or rollback is active' >&2; exit 1; }
current=$(uci get "$key")
case "$current" in
 /tmp/resolv.conf.auto) action=fresh;;
 /tmp/tx3-dns/resolv.conf)
    action=upgrade
    [ -d "$base" ] && [ -f "$base/original-resolvfile" ] && [ -x "$init" ]
    [ "$(cat "$base/original-resolvfile")" = /tmp/resolv.conf.auto ];;
 *) echo "Resolver option is not owned by this installer: $current" >&2; exit 1;;
esac
[ "$action" = upgrade ] || [ -s /tmp/resolv.conf.auto ]

rm -rf "$stage"
mkdir -m 755 "$stage"
for f in $files; do cp "$f" "$stage/$f"; chmod 700 "$stage/$f"; done
printf '%s\n' /tmp/resolv.conf.auto >"$stage/original-resolvfile"
printf '%s\n' 'TX3-ADGUARD-C' >"$stage/release"
cp tx3-dns "$stage/tx3-dns.init"
chmod 755 "$stage/tx3-dns.init"
for f in $files; do sh -n "$stage/$f"; done
sh test-state.sh >/dev/null

changed=0
cleanup() {
    rc=$?
    trap - EXIT
    rm -rf "$stage"
    if [ "$rc" -ne 0 ] && [ "$changed" = 1 ]; then
        exec 9>&-
        if [ "$action" = upgrade ] && [ -d "$backup/previous" ]; then
            echo 'Upgrade failed; restoring the previous installed version.' >&2
            [ ! -x "$init" ] || "$init" stop || true
            rm -rf "$base"
            mv "$backup/previous" "$base"
            cp "$base/tx3-dns.init" "$init"
            chmod 755 "$init"
            "$init" start || echo 'Previous version restored but failed to start; inspect locally.' >&2
        else
            echo 'Activation failed; invoking protected rollback.' >&2
            sh "$base/rollback.sh" || echo 'Rollback incomplete; inspect /opt/tx3-dns-backup.' >&2
        fi
    fi
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Probe exactly the accepted TCP DNS path before changing dnsmasq.
sh "$stage/probe.sh"
if [ "$action" = fresh ]; then
    mkdir -p "$backup"
    chmod 700 "$backup"
    printf '%s\n' "$current" >"$backup/original-resolvfile"
    [ -f "$backup/dnsmasq.conf.before" ] || cp "$cfg" "$backup/dnsmasq.conf.before"
else
    "$init" stop
    rm -rf "$backup/previous"
    mkdir -p "$backup"
    mv "$base" "$backup/previous"
    changed=1
fi
mv "$stage" "$base"
[ "$action" = upgrade ] || changed=1
cp "$base/tx3-dns.init" "$init"
chmod 755 "$init"

sh "$base/apply.sh" fallback
if [ "$action" = fresh ]; then
    "$init" enable
    uci set "$key=/tmp/tx3-dns/resolv.conf"
    uci commit dhcp
    /etc/init.d/dnsmasq restart
else
    "$init" enable
fi
cfg=$(grep -l '^resolv-file=/tmp/tx3-dns/resolv.conf$' /var/etc/dnsmasq.conf* | head -n 1)
[ -n "$cfg" ]
"$init" start

i=0
while [ "$i" -lt 3 ]; do
    services=$(ubus call service list '{"name":"tx3-dns"}')
    if printf '%s\n' "$services" | grep -q 'controller' && printf '%s\n' "$services" | grep -q 'guard'; then break; fi
    i=$((i + 1)); sleep 1
done
[ "$i" -lt 3 ]
# TCP connect checks router DNS serviceability; it is not the TX3 health probe.
timeout -t 2 nc 192.168.31.1 53 </dev/null >/dev/null 2>&1
changed=0
echo "Candidate $action activated. Complete unverified hardware UAT; rollback on any failure."
