#!/bin/sh
# Independent process. On stale heartbeat restore fallback without killing dnsmasq.
set -eu
base=$(dirname "$0")
dir=/tmp/tx3-dns
while :; do
    now=$(cut -d. -f1 /proc/uptime)
    last=$(cat "$dir/heartbeat" 2>/dev/null || echo 0)
    case "$last" in ''|*[!0-9]*) last=0;; esac
    if [ "$last" -eq 0 ] || [ "$now" -lt "$last" ] || [ "$((now-last))" -gt 15 ]; then
        mode=$(cat "$dir/mode" 2>/dev/null || echo unknown)
        if [ "$mode" != fallback ]; then
            sh "$base/apply.sh" fallback || true
            logger -t tx3-dns "stale heartbeat: restore fallback" || true
        fi
    fi
    sleep 3
done
