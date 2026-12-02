#!/bin/sh
# Render to stdout only. Router adapter must own a separate resolver file.
set -eu
[ "$#" -eq 2 ] || exit 2
mode=$1
tx3=$2
# Canonical decimal IPv4; reject multicast, unspecified, and loopback.
printf '%s\n' "$tx3" | awk -F. 'NF!=4{exit 1} {for(i=1;i<=4;i++) if($i !~ /^(0|[1-9][0-9]?[0-9]?)$/ || $i>255) exit 1; if($1==0 || $1==127 || $1>=224) exit 1}' || exit 2
case "$mode" in
 primary) printf 'nameserver %s\n' "$tx3";;
 fallback) printf 'nameserver 94.140.14.14\nnameserver 94.140.15.15\n';;
 *) exit 2;;
esac
