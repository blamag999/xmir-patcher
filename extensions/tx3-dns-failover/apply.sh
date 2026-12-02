#!/bin/sh
set -eu
umask 077
dir=/tmp/tx3-dns
[ "$#" = 1 ] || exit 2
mode=$1
case "$mode" in primary|fallback) ;; *) exit 2;; esac
mkdir -p "$dir"
exec 9>"$dir/lock"
flock -x 9
tmp=$(mktemp "$dir/resolv.XXXXXX")
trap 'rm -f "$tmp"' EXIT
case "$mode" in
 primary) printf 'nameserver 192.168.31.11\n' >"$tmp";;
 fallback)
    # Both addresses verified in hardware UAT. Do not copy arbitrary WAN entries.
    printf 'nameserver 94.140.14.14\nnameserver 94.140.15.15\n' >"$tmp";;
esac
chmod 644 "$tmp"
if [ ! -f "$dir/resolv.conf" ] || ! cmp -s "$tmp" "$dir/resolv.conf"; then
    sleep 1
    mv -f "$tmp" "$dir/resolv.conf"
    logger -t tx3-dns "DNS switched to $mode" || true
fi
printf '%s\n' "$mode" >"$dir/mode.new"
mv -f "$dir/mode.new" "$dir/mode"
