#!/bin/sh
# Read-only inventory. Do not print addresses, routes or credentials.
PATH=/opt/sbin:/opt/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH
uname -smr
busybox 2>&1 | head -n 1
if command -v opkg >/dev/null; then
    opkg print-architecture
    opkg list-installed | grep -E '^(entware-release|libc|busybox|ip-full|iptables|nftables|ipset) '
fi
for tool in ip iptables ip6tables nft ipset sha256sum; do
    command -v "$tool" || echo "$tool unavailable"
done
for path in /opt/etc/init.d /opt/etc/ndm/netfilter.d /dev/net/tun; do
    if [ -e "$path" ]; then echo "$path present"; else echo "$path absent"; fi
done
if [ -c /dev/net/tun ] && [ -w /dev/net/tun ]; then echo 'TUN character device writable'; fi
for mod in tun xt_TPROXY xt_socket xt_mark xt_REDIRECT nf_tables ip_set nf_conntrack; do
    if [ -d "/sys/module/$mod" ]; then echo "$mod visible"; else echo "$mod unknown"; fi
done
for family in -4 -6; do
    if ip "$family" rule show >/dev/null 2>&1; then echo "$family rules readable"; else echo "$family rules unknown"; fi
done
grep '^CapEff:' /proc/self/status
df -k /opt | awk 'END {print "free KiB:", $4}'
grep -E '^(MemTotal|MemAvailable):' /proc/meminfo
