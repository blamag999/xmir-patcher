#!/bin/sh
set -eu
umask 077
dir=/tmp/tx3-dns
base=$(dirname "$0")
[ "$#" = 1 ] || exit 2
mode=$1
case "$mode" in primary|fallback) ;; *) exit 2;; esac
mkdir -p "$dir"
exec 9>"$dir/lock"
flock -x 9
tmp=$(mktemp "$dir/resolv.XXXXXX")
mode_tmp="$dir/mode.$$"
trap 'rm -f "$tmp" "$mode_tmp"' EXIT INT TERM
sh "$base/render-resolvers.sh" "$mode" 192.168.31.11 >"$tmp"
chmod 644 "$tmp"
if [ ! -f "$dir/resolv.conf" ] || ! cmp -s "$tmp" "$dir/resolv.conf"; then
    mv -f "$tmp" "$dir/resolv.conf"
    logger -t tx3-dns "DNS switched to $mode" || true
fi
printf '%s\n' "$mode" >"$mode_tmp"
mv -f "$mode_tmp" "$dir/mode"
