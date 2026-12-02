#!/bin/sh
# Host-safe focused checks. These do not constitute router hardware UAT.
set -eu
base=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
for f in "$base"/*.sh "$base/tx3-dns"; do sh -n "$f"; done
sh "$base/test-state.sh"

[ "$(sh "$base/render-resolvers.sh" primary 192.168.31.11)" = 'nameserver 192.168.31.11' ]
[ "$(sh "$base/render-resolvers.sh" fallback 192.168.31.11)" = 'nameserver 94.140.14.14
nameserver 94.140.15.15' ]
if sh "$base/render-resolvers.sh" primary 127.0.0.1 >/dev/null 2>&1; then exit 1; fi

grep -q 'timeout -t 2 nc 192.168.31.11 53' "$base/probe.sh"
grep -q "hexdump -v -e '1/1 \"%u \"'" "$base/probe.sh"
grep -q '\$((now-last))" -ge 15' "$base/guard.sh"
[ "$(sed -n 's/^START=//p' "$base/tx3-dns")" = 15 ]
grep -q "START=//p' /etc/init.d/dnsmasq).* = 19" "$base/install.sh"
! grep -Eqi 'blocky|emergency|third[- ]level|nslookup' "$base"/state.sh "$base"/probe.sh "$base"/controller.sh "$base"/apply.sh "$base"/guard.sh
! grep -Eq 'dnsmasq (restart|reload)|/etc/init.d/dnsmasq' "$base"/apply.sh "$base"/controller.sh "$base"/guard.sh

# apply.sh owns only /tmp runtime state. Refuse to disturb an active instance.
runtime=/tmp/tx3-dns
[ ! -e "$runtime" ] || { echo "SKIP contention/atomic test: $runtime exists"; echo PASS; exit 0; }
trap 'rm -rf "$runtime"' EXIT INT TERM
i=0
while [ "$i" -lt 12 ]; do
    if [ $((i % 2)) -eq 0 ]; then mode=primary; else mode=fallback; fi
    sh "$base/apply.sh" "$mode" &
    i=$((i + 1))
done
wait
mode=$(cat "$runtime/mode")
case "$mode" in primary|fallback) ;; *) exit 1;; esac
expected=$(sh "$base/render-resolvers.sh" "$mode" 192.168.31.11)
[ "$(cat "$runtime/resolv.conf")" = "$expected" ]
[ -z "$(find "$runtime" -type f ! -name lock ! -name mode ! -name resolv.conf)" ]
echo PASS
