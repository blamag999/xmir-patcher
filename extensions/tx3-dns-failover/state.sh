#!/bin/sh
# Pure state machine, no router configuration changes. Source from verified adapter.
# Inputs: mode, successes, failures, probe (ok/fail).
# Output: mode successes failures. Boot state: fallback 0 0.
transition() {
    [ "$#" -eq 4 ] || return 2
    case "$1" in primary|fallback) ;; *) return 2;; esac
    case "$2" in 0|1|2|3) ;; *) return 2;; esac
    case "$3" in 0|1|2) ;; *) return 2;; esac
    case "$4" in ok|fail) ;; *) return 2;; esac
    mode=$1; successes=$2; failures=$3
    if [ "$4" = ok ]; then
        failures=0
        [ "$successes" -ge 3 ] || successes=$((successes + 1))
        [ "$successes" -lt 3 ] || mode=primary
    else
        successes=0
        [ "$failures" -ge 2 ] || failures=$((failures + 1))
        [ "$failures" -lt 2 ] || mode=fallback
    fi
    printf '%s %s %s\n' "$mode" "$successes" "$failures"
}
