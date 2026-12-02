#!/bin/sh
# Only owns /tmp/tx3-dns. Never edit the WAN resolver file.
set -eu
umask 077
dir=/tmp/tx3-dns
[ "$#" = 1 ] || exit 2
mode=$1
case "$mode" in primary|fallback|wan) ;; *) exit 2;; esac
mkdir -p "$dir"
exec 9>"$dir/lock"
flock -x 9
tmp=$(mktemp "$dir/resolv.XXXXXX")
trap 'rm -f "$tmp"' EXIT
case "$mode" in
 primary|fallback) sh "$(dirname "$0")/render-resolvers.sh" "$mode" 192.168.31.11 >"$tmp";;
 wan)
    # Only IPv4 global or WAN-side resolvers; exclude local LAN, loopback and TX3.
    awk '$1=="nameserver" && NF==2 {
      n=split($2,a,"."); if(n!=4) next;
      for(i=1;i<=4;i++) if(a[i]!~/^[0-9]+$/ || a[i]>255) next;
      if(a[1]==0 || a[1]==127 || a[1]>=224 || (a[1]==192 && a[2]==168 && (a[3]==31 || a[3]==32))) next;
      if($2=="192.168.1.3") next;
      if(!seen[$2]++) print "nameserver " $2
    }' /tmp/resolv.conf.auto >"$tmp"
    [ -s "$tmp" ] || exit 1;;
esac
chmod 644 "$tmp"
# dnsmasq 2.80 polls mtime; avoid same-second mtime when replacing.
if [ -f "$dir/resolv.conf" ] && cmp -s "$tmp" "$dir/resolv.conf"; then
    :
else
    if [ -f "$dir/resolv.conf" ]; then sleep 1; fi
    mv -f "$tmp" "$dir/resolv.conf"
fi
printf '%s\n' "$mode" >"$dir/mode.new"
mv -f "$dir/mode.new" "$dir/mode"
