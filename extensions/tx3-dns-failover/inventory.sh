#!/bin/sh
# Read-only, run locally on CR8806. Do not print full configuration or credentials.
set -eu
echo '=== firmware / tools ==='
uname -m
dnsmasq --version | head -n 2
for x in timeout nslookup ubus uci procd flock logger; do
    command -v "$x" || true
done
echo '=== DNS settings ==='
for key in noresolv resolvfile strictorder allservers port; do
    printf '%s=' "$key"
    uci -q get "dhcp.@dnsmasq[0].$key" || true
done
echo '=== resolver files (metadata only) ==='
for f in /tmp/resolv.conf.auto /tmp/resolv.conf.d/resolv.conf.auto /etc/resolv.conf; do
    [ ! -e "$f" ] || ls -ld "$f"
done
echo '=== generated dnsmasq config (selected directives) ==='
for f in /var/etc/dnsmasq.conf* /tmp/etc/dnsmasq.conf*; do
    [ -f "$f" ] || continue
    echo "$f"
    grep -E '^(resolv-file=|no-resolv$|strict-order$|all-servers$|port=)' "$f" || true
    printf 'explicit upstream count: '
    grep -c '^server=' "$f" || true
done
echo '=== DHCPv6 / RA ==='
for key in ra dhcpv6 dns_service; do
    printf '%s=' "$key"
    uci -q get "dhcp.lan.$key" || true
done
