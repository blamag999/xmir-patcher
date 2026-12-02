#!/bin/sh
# Adapter contract: executable probe returns 0 healthy, apply MODE atomically
# changes dedicated resolver file; supervisor must independently restore fallback.
# No real router configuration modified by this script alone.
set -eu
[ "$#" -eq 2 ] || exit 2
probe=$1
apply=$2
[ -x "$probe" ] && [ -x "$apply" ]
. "$(dirname "$0")/state.sh"
command -v timeout >/dev/null
mode=fallback; successes=0; failures=0
trap 'exit 0' INT TERM
trap '"$apply" fallback || true' EXIT
"$apply" fallback
while :; do
    if timeout 1 "$probe"; then result=ok; else result=fail; fi
    next=$(transition "$mode" "$successes" "$failures" "$result")
    set -- $next
    if [ "$1" != "$mode" ]; then
        "$apply" "$1"
        logger -t tx3-dns-failover "$mode -> $1"
    fi
    mode=$1; successes=$2; failures=$3
    sleep 4
done
