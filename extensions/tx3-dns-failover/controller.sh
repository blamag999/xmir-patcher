#!/bin/sh
# Two-state controller, verified TCP probe method on CR8806.
set -eu
base=$(dirname "$0")
dir=/tmp/tx3-dns
. "$base/state.sh"
sh "$base/apply.sh" fallback
mode=fallback; successes=0; failures=0
trap 'exit 0' INT TERM
trap 'sh "$base/apply.sh" fallback || true' EXIT
heartbeat() {
    cut -d. -f1 /proc/uptime >"$dir/heartbeat.new"
    mv -f "$dir/heartbeat.new" "$dir/heartbeat"
}
while :; do
    heartbeat
    actual=$(cat "$dir/mode" 2>/dev/null || echo unknown)
    if [ "$actual" != "$mode" ]; then
        case "$actual" in primary|fallback) mode=$actual;; *) sh "$base/apply.sh" fallback; mode=fallback;; esac
        successes=0; failures=0
    fi
    if sh "$base/probe.sh"; then result=ok; else result=fail; fi
    next=$(transition "$mode" "$successes" "$failures" "$result")
    set -- $next
    if [ "$1" != "$mode" ]; then sh "$base/apply.sh" "$1"; fi
    mode=$1; successes=$2; failures=$3
    printf '%s mode=%s good=%s bad=%s\n' "$(date +%H:%M:%S)" "$mode" "$successes" "$failures" >"$dir/debug.new"
    mv -f "$dir/debug.new" "$dir/debug"
    heartbeat
    # The measured device cadence is three seconds: 2 failures ~= 6 seconds,
    # 3 successes plus bounded probes ~= 14 seconds. Keep this value stable.
    sleep 3
done
