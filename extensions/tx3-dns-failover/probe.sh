#!/bin/sh
# BusyBox nslookup output must be checked against the real firmware during UAT.
# Fixed known domain is a service check; cached answer may mask upstream failure.
set -eu
[ "$#" = 1 ] || exit 2
case "$1" in 192.168.31.11|94.140.14.14|94.140.15.15) ;; *) exit 2;; esac
out=$(timeout 1 nslookup example.com "$1" 2>&1) || exit 1
printf '%s\n' "$out" | awk '
  /^(Name:|Non-authoritative answer:)/ {answer=1}
  answer && /^Address([[:space:]][0-9]+)?:[[:space:]]/ {
    for(i=2;i<=NF;i++){
      n=split($i,a,"."); if(n!=4) continue;
      ok=1; for(j=1;j<=4;j++) if(a[j]!~/^[0-9]+$/ || a[j]>255) ok=0;
      if(ok && a[1]>0 && a[1]!=127 && a[1]<224 && $i!="192.168.31.11") found=1
    }
  }
  END {exit !found}'
