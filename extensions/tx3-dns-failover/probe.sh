#!/bin/sh
# CR8806 BusyBox 1.25.1: actual TCP DNS query, not firmware nslookup.
# Fixed example.com can be cached; does not guarantee uncached upstream health.
set -eu
[ "$#" -eq 0 ] || exit 2
result=$(printf '\000\035\022\064\001\000\000\001\000\000\000\000\000\000\007example\003com\000\000\001\000\001' |
    timeout -t 2 nc 192.168.31.11 53 2>/dev/null |
    hexdump -v -e '1/1 "%u "')
printf '%s\n' "$result" | awk '
{for(i=1;i<=NF;i++) b[++n]=$i}
END {
 if(n<14 || b[1]*256+b[2]!=n-2) exit 1
 if(b[3]!=18 || b[4]!=52 || b[5]<128 || b[6]%16!=0) exit 1
 if(b[7]*256+b[8]!=1 || b[9]*256+b[10]<1) exit 1
 exit 0
}'
