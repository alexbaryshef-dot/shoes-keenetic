#!/bin/sh
# Invoked with fixed arguments from sk-web, inside a private staging directory.
set -eu
umask 077
export PATH=/opt/bin:/opt/sbin:/bin:/usr/bin:/sbin:/usr/sbin
src=$1 dst=$2 port=$3 mac=$4 parent=$5
case "$6" in
    tcp|udp) protocols=$6 ;;
    both) protocols="tcp udp" ;;
    *) exit 1 ;;
esac
dev=sktrial
table=29637
prio=1365
mark=0x5c36
chain=SK_TRIAL4
prefix="$dst/32"
checkip=$dst
use_chain=0
if [ "$port" = 0 ]; then
    use_chain=1
    prefix=0.0.0.0/0
    checkip=1.1.1.1
elif [ "$dst" = 192.0.2.123 ] && [ "$port" = 39772 ] && [ "${SK_TRACE_TEST:-}" = 1 ]; then
    use_chain=1
fi
core=
timer=
lock=/tmp/shoes-keenetic-trial.lock
mkdir "$lock" || { touch clean; exit 1; }
echo preflight >stage
match(){
    if [ "$port" = 0 ]; then
        iptables -t mangle "$1" PREROUTING -i br0 -s "$src/32" -p "$proto" -m mac --mac-source "$mac" -m mark --mark 0 -j "$chain"
        return
    fi
    if [ "$use_chain" = 1 ]; then
        iptables -t mangle "$1" PREROUTING -i br0 -s "$src/32" -d "$dst/32" -p "$proto" --dport "$port" -m mac --mac-source "$mac" -m mark --mark 0 -j "$chain"
        return
    fi
    iptables -t mangle "$1" PREROUTING -i br0 -s "$src/32" -d "$dst/32" -p "$proto" --dport "$port" -m mac --mac-source "$mac" -m mark --mark 0 -j MARK --set-mark "$mark"
}
out(){
    if [ "$port" = 0 ]; then
        iptables "$1" FORWARD -i br0 -o "$dev" -s "$src/32" -p "$proto" -m mark --mark "$mark" -j ACCEPT
        return
    fi
    iptables "$1" FORWARD -i br0 -o "$dev" -s "$src/32" -d "$dst/32" -p "$proto" --dport "$port" -j ACCEPT
}
back(){
    if [ "$port" = 0 ]; then
        iptables "$1" FORWARD -i "$dev" -o br0 -d "$src/32" -p "$proto" -m conntrack --ctstate ESTABLISHED -j ACCEPT
        return
    fi
    iptables "$1" FORWARD -i "$dev" -o br0 -s "$dst/32" -d "$src/32" -p "$proto" --sport "$port" -m conntrack --ctstate ESTABLISHED -j ACCEPT
}
policy(){
    ip -4 rule "$1" pref "$prio" from "$src/32" to "$prefix" iif br0 fwmark "$mark" lookup "$table"
}
exclusions(){
    printf '%s\n' 0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.0.0.0/24 192.0.2.0/24 192.88.99.0/24 192.168.0.0/16 198.18.0.0/15 198.51.100.0/24 203.0.113.0/24 224.0.0.0/4 240.0.0.0/4
    if [ "$port" = 0 ]; then cat endpoints; fi
    echo "$routes" | awk '/scope link|dev br[0-9]/ && $1 ~ /^[0-9.]+(\/[0-9]+)?$/ && $1!="0.0.0.0/0" {print $1}'
}
prepare_chain(){
    iptables -t mangle -N "$chain"
    iptables -t mangle -A "$chain" -m addrtype --dst-type LOCAL -j RETURN
    iptables -t mangle -A "$chain" -m conntrack --ctdir REPLY -j RETURN
    for p in tcp udp; do
        iptables -t mangle -A "$chain" -p "$p" --dport 53 -j RETURN
    done
    iptables -t mangle -A "$chain" -p udp --dport 67:68 -j RETURN
    exclusions | sort -u >exclude
    while read -r net; do
        [ -n "$net" ] || continue
        if [ "$port" = 39772 ] && [ "$net" = 192.0.2.0/24 ]; then continue; fi
        iptables -t mangle -A "$chain" -d "$net" -j RETURN
    done <exclude
    iptables -t mangle -A "$chain" -j MARK --set-mark "$mark"
}
remove(){
    for proto in $protocols; do match -D 2>/dev/null || :; done
    policy del 2>/dev/null || :
    ip -4 route del "$prefix" dev "$dev" table "$table" 2>/dev/null || :
    if [ "$use_chain" = 1 ]; then
        iptables -t mangle -F "$chain" 2>/dev/null || :
        iptables -t mangle -X "$chain" 2>/dev/null || :
    fi
    for proto in $protocols; do
        out -D 2>/dev/null || :
        back -D 2>/dev/null || :
    done
}
clean(){
    trap - EXIT INT TERM HUP
    if [ -n "$timer" ]; then remove; fi
    if [ -n "$core" ]; then kill "$core" 2>/dev/null || :; wait "$core" || :; fi
    if [ -n "$timer" ]; then
        rules=$(ip -4 rule show) || exit 1
        fw=$(iptables -S FORWARD) || exit 1
        marks=$(iptables -t mangle -S) || exit 1
        if echo "$marks" | grep -q "$chain"; then exit 1; fi
        if echo "$rules" | grep -q "^$prio:" || echo "$fw" | grep -q "$dev" || echo "$marks" | grep -q "$mark" || ip link show "$dev" >/dev/null 2>&1 || ip -4 route show table "$table" 2>/dev/null | grep -q .; then exit 1; fi
        kill "$timer" 2>/dev/null || :
    fi
    rmdir "$lock"
    touch clean
}
trap clean EXIT
trap 'exit 1' INT TERM HUP
[ "$(cat /proc/sys/net/ipv4/ip_forward)" = 1 ]
[ -c /dev/net/tun ]
fw=$(iptables -S FORWARD)
marks=$(iptables -t mangle -S)
rules=$(ip -4 rule show)
nat=$(iptables -t nat -S PREROUTING)
if echo "$marks $nat" | grep -Eq 'AWGM-(TPROXY|REDIRECT)|0x5c36|SK_TRIAL4'; then exit 1; fi
if echo "$rules" | grep -Eq '^1365:|lookup 29637( |$)|0x5c36'; then exit 1; fi
if ip link show "$dev" >/dev/null 2>&1 || echo "$fw" | grep -q "$dev" || ip -4 route show table "$table" 2>/dev/null | grep -q .; then exit 1; fi
routes=$(ip -4 route show table all)
if echo "$routes" | grep -Fq '198.18.253.45'; then exit 1; fi
ip -4 route get "$src" | grep -Eq 'dev br0( |$)'
ip -4 route get "$checkip" | awk 'NR==1 && $1!="local" {for(i=1;i<NF;i++) if($i=="dev" && $(i+1)!~/^(br|lo)/) ok=1} END{exit !ok}'
echo core >stage
"$SK_PREFIX/bin/shoes" check tun.yaml
"$SK_PREFIX/bin/shoes" --no-reload tun.yaml &
core=$!
sleep 1
kill -0 "$core"
ip link show "$dev" >/dev/null
( trap - EXIT; sleep 135; remove ) </dev/null >/dev/null 2>&1 &
timer=$!
echo policy >stage
if [ "$use_chain" = 1 ]; then prepare_chain; fi
ip -4 route add "$prefix" dev "$dev" table "$table"
policy add
ip -4 route get "$checkip" from "$src" iif br0 mark "$mark" | grep -q "dev $dev"
echo forward >stage
insert=-I
if [ "$port" = 0 ]; then insert=-A; fi
for proto in $protocols; do back "$insert"; out "$insert"; done
echo mark >stage
for proto in $protocols; do match "$insert"; done
echo monitor >stage
touch ready
i=0
while [ "$i" -lt 120 ] && [ ! -f stop ]; do
    sleep 1
    i=$((i+1))
    kill -0 "$parent"
    kill -0 "$core"
    for proto in $protocols; do match -C; done
    if [ $((i%5)) = 0 ]; then
        nat=$(iptables -t nat -S PREROUTING)
        mangle=$(iptables -t mangle -S PREROUTING)
        if echo "$nat $mangle" | grep -Eq 'AWGM-(REDIRECT|TPROXY)'; then exit 1; fi
        ip -4 route get "$checkip" from "$src" iif br0 mark "$mark" | grep -q "dev $dev"
        if [ "$port" = 0 ]; then
            iptables -t mangle -C "$chain" -j MARK --set-mark "$mark"
            for proto in $protocols; do out -C; back -C; done
        fi
    fi
done
