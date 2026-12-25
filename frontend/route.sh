#!/bin/sh
# Invoked with fixed arguments from sk-web, inside a private staging directory.
set -eu
umask 077
export PATH=/opt/bin:/opt/sbin:/bin:/usr/bin
src=$1 dst=$2 port=$3 mac=$4 parent=$5
dev=sktrial
table=29637
prio=1365
mark=0x5c36
core=
timer=
echo preflight >stage
match(){
    iptables -t mangle "$1" PREROUTING -i br0 -s "$src/32" -d "$dst/32" -p tcp --dport "$port" -m mac --mac-source "$mac" -m mark --mark 0 -j MARK --set-mark "$mark"
}
out(){
    iptables "$1" FORWARD -i br0 -o "$dev" -s "$src/32" -d "$dst/32" -p tcp --dport "$port" -j ACCEPT
}
back(){
    iptables "$1" FORWARD -i "$dev" -o br0 -s "$dst/32" -d "$src/32" -p tcp --sport "$port" -m conntrack --ctstate ESTABLISHED -j ACCEPT
}
policy(){
    ip -4 rule "$1" pref "$prio" from "$src/32" to "$dst/32" iif br0 fwmark "$mark" lookup "$table"
}
remove(){
    match -D 2>/dev/null || :
    policy del 2>/dev/null || :
    ip -4 route del "$dst/32" dev "$dev" table "$table" 2>/dev/null || :
    out -D 2>/dev/null || :
    back -D 2>/dev/null || :
}
clean(){
    trap - EXIT INT TERM HUP
    if [ -n "$timer" ]; then remove; fi
    if [ -n "$core" ]; then kill "$core" 2>/dev/null || :; wait "$core" || :; fi
    if [ -n "$timer" ]; then
        rules=$(ip -4 rule show) || exit 1
        fw=$(iptables -S FORWARD) || exit 1
        marks=$(iptables -t mangle -S PREROUTING) || exit 1
        if echo "$rules" | grep -q "^$prio:" || echo "$fw" | grep -q "$dev" || echo "$marks" | grep -q "$mark" || ip link show "$dev" >/dev/null 2>&1 || ip -4 route show table "$table" 2>/dev/null | grep -q .; then exit 1; fi
        kill "$timer" 2>/dev/null || :
    fi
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
if echo "$marks $nat" | grep -Eq 'AWGM-(TPROXY|REDIRECT)|0x5c36'; then exit 1; fi
if echo "$rules" | grep -Eq '^1365:|lookup 29637( |$)|0x5c36'; then exit 1; fi
if ip link show "$dev" >/dev/null 2>&1 || echo "$fw" | grep -q "$dev" || ip -4 route show table "$table" 2>/dev/null | grep -q .; then exit 1; fi
routes=$(ip -4 route show table all)
if echo "$routes" | grep -Fq '198.18.253.45'; then exit 1; fi
ip -4 route get "$src" | grep -Eq 'dev br0( |$)'
ip -4 route get "$dst" | awk 'NR==1 && $1!="local" {for(i=1;i<NF;i++) if($i=="dev" && $(i+1)!~/^(br|lo)/) ok=1} END{exit !ok}'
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
ip -4 route add "$dst/32" dev "$dev" table "$table"
policy add
ip -4 route get "$dst" from "$src" iif br0 mark "$mark" | grep -q "dev $dev"
echo forward >stage
back -I
out -I
echo mark >stage
match -I
echo monitor >stage
touch ready
i=0
while [ "$i" -lt 120 ] && [ ! -f stop ]; do
    sleep 1
    i=$((i+1))
    kill -0 "$parent"
    kill -0 "$core"
    match -C
    if [ $((i%5)) = 0 ]; then
        nat=$(iptables -t nat -S PREROUTING)
        if echo "$nat" | grep -q AWGM-REDIRECT; then exit 1; fi
        ip -4 route get "$dst" from "$src" iif br0 mark "$mark" | grep -q "dev $dev"
    fi
done
