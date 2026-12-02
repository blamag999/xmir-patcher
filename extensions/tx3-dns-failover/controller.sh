#!/bin/sh
# Run under procd. All persistent config changes are installer-owned.
set -eu
base=$(dirname "$0")
dir=/tmp/tx3-dns
. "$base/state.sh"
sh "$base/apply.sh" fallback
mode=fallback; successes=0; failures=0; public_fail=0
trap 'exit 0' INT TERM
trap 'sh "$base/apply.sh" fallback || true' EXIT
heartbeat() {
    cut -d. -f1 /proc/uptime >"$dir/heartbeat.new"
    mv -f "$dir/heartbeat.new" "$dir/heartbeat"
}
while :; do
    heartbeat
    actual=$(cat "$dir/mode" 2>/dev/null || echo fallback)
    if [ "$actual" != "$mode" ]; then mode=$actual; successes=0; failures=0; fi
    state_mode=$mode
    [ "$mode" != wan ] || state_mode=fallback
    if sh "$base/probe.sh" 192.168.31.11; then result=ok; else result=fail; fi
    next=$(transition "$state_mode" "$successes" "$failures" "$result")
    set -- $next
    desired=$1; successes=$2; failures=$3
    if [ "$desired" = fallback ]; then
        if sh "$base/probe.sh" 94.140.14.14 || sh "$base/probe.sh" 94.140.15.15; then
            public_fail=0
        else
            [ "$public_fail" -ge 2 ] || public_fail=$((public_fail+1))
            if [ "$public_fail" -ge 2 ] || [ "$mode" = wan ]; then desired=wan; fi
        fi
    else
        public_fail=0
    fi
    if [ "$desired" != "$mode" ]; then
        if sh "$base/apply.sh" "$desired"; then
            logger -t tx3-dns "$mode -> $desired"
            mode=$desired
        fi
    fi
    heartbeat
    sleep 4
done
