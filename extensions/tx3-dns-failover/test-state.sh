#!/bin/sh
set -eu
. "$(dirname "$0")/state.sh"
check() {
    expected=$1; shift
    actual=$(transition "$@")
    [ "$actual" = "$expected" ] || { echo "FAIL: $* -> $actual"; exit 1; }
}
check 'fallback 1 0' fallback 0 0 ok
check 'fallback 2 0' fallback 1 0 ok
check 'primary 3 0' fallback 2 0 ok
check 'primary 0 1' primary 3 0 fail
check 'fallback 0 2' primary 0 1 fail
check 'primary 1 0' primary 0 1 ok
check 'fallback 0 1' fallback 2 0 fail
check 'fallback 0 2' fallback 0 2 fail
if transition invalid 0 0 ok; then exit 1; fi
echo PASS
