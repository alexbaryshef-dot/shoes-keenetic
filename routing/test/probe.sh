#!/bin/sh
set -eu
umask 077
export PATH=/opt/bin:/opt/sbin:/bin:/usr/bin
exec 2>&1
client=${SSH_CONNECTION%% *}
mode=$4
[ "$client" = "$2" ] || { echo "unexpected SSH source"; exit 1; }
dir=$(mktemp -d /opt/sk-route.XXXXXX)
cd "$dir"
dev=sktest4
dst=192.0.2.123
table=29636
prio=1363
tun=198.18.253.41
core= echo_pid= timer=
nat_test(){
    iptables -t nat "$1" PREROUTING -i "$lan" -s "$client/32" -d "$dst/32" -p tcp --dport 39772 -j SK_TEST_NAT
}
out(){
    iptables "$1" FORWARD -i "$lan" -o "$dev" -s "$client/32" -d "$dst/32" -p tcp --dport 39772 -j ACCEPT
}
back(){
    iptables "$1" FORWARD -i "$dev" -o "$lan" -s "$dst/32" -d "$client/32" -p tcp --sport 39772 -m conntrack --ctstate ESTABLISHED -j ACCEPT
}
remove_rule(){
    if [ "$mode" = compare ]; then
    nat_test -D 2>/dev/null || :
    iptables -t nat -D SK_TEST_NAT -j ACCEPT 2>/dev/null || :
    iptables -t nat -X SK_TEST_NAT 2>/dev/null || :
    ip -4 rule del pref 23 from "$client/32" to "$dst/32" iif "$lan" lookup "$table" 2>/dev/null || :
    fi
    out -D 2>/dev/null || :
    back -D 2>/dev/null || :
    ip -4 rule del pref 1364 from "$tun/32" to "$dst/32" lookup "$table" 2>/dev/null || :
    ip -4 rule del pref "$prio" from "$client/32" to "$dst/32" iif "$lan" lookup "$table" 2>/dev/null || :
    ip -4 route del "$dst/32" dev "$dev" table "$table" 2>/dev/null || :
}
cleanup(){
    trap - EXIT INT TERM HUP
    if [ -n "$timer" ]; then
        remove_rule
        kill "$timer" 2>/dev/null || :
    fi
    if [ -n "$core" ]; then kill "$core" 2>/dev/null || :; wait "$core" || :; fi
    if [ -n "$echo_pid" ]; then kill "$echo_pid" 2>/dev/null || :; wait "$echo_pid" || :; fi
    if [ -f core.log ]; then tail -n 10 core.log; fi
    if [ -n "$timer" ]; then
        after_fw=$(iptables -S FORWARD) || exit 1
        after_nat=$(iptables -t nat -S) || exit 1
        after_policy=$(ip -4 rule show) || exit 1
        if echo "$after_policy" | grep -Eq '^(23|136[34]):' || ip -4 route show table "$table" 2>/dev/null | grep -q . || ip link show "$dev" >/dev/null 2>&1 || echo "$after_fw" | grep -q "$dev" || echo "$after_nat" | grep -q SK_TEST_NAT; then
            echo "cleanup requires inspection"
        else echo "PASS: policy, route and TUN removed"; fi
    fi
    rm -f pack.tar shoes sk-echo test.yaml core.log
    rmdir "$dir"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
cat >pack.tar
echo "$1  pack.tar" | sha256sum -c -
tar xf pack.tar
chmod 700 shoes sk-echo
lan=$(ip -4 route get "$client" | awk 'NR==1 {for(i=1;i<NF;i++) if($i=="dev") print $(i+1)}')
[ -n "$lan" ]
[ "$lan" = br0 ] || exit 1
echo "LAN=$lan forwarding=$(cat /proc/sys/net/ipv4/ip_forward)"
[ "$(cat /proc/sys/net/ipv4/ip_forward)" = 1 ]
[ -c /dev/net/tun ]
fw=$(iptables -S FORWARD)
nat=$(iptables -t nat -S)
echo "$nat" | awk '/^-A PREROUTING .*AWGM-REDIRECT/{n++} END{print "AWGM NAT hooks:",n+0}'
iptables -t mangle -S PREROUTING | awk '/AWGM-TPROXY/{n++} END{print "AWGM UDP hooks:",n+0}'
if pidof sing-box >/dev/null; then echo 'sing-box running'; else echo 'sing-box not detected'; fi
if echo "$nat" | grep -q SK_TEST_NAT || ip -4 rule show | grep -q '^23:'; then echo 'reserved objects busy'; exit 1; fi
if echo "$fw" | grep -q "$dev" || ip -4 rule show | grep -q '^1364:'; then echo 'reserved objects busy'; exit 1; fi
if ip link show "$dev" >/dev/null 2>&1 || ip -4 rule show | grep -Eq "^$prio:|lookup $table( |$)" || ip -4 route show table "$table" 2>/dev/null | grep -q .; then echo 'reserved objects busy'; exit 1; fi
if ip -4 route show table all | grep -F -e "$tun" -e "$dst"; then echo 'addresses busy'; exit 1; fi
cat >test.yaml <<'YAML'
- device_name: sktest4
  address: "198.18.253.41"
  netmask: "255.255.255.255"
  mtu: 1400
  segmentation_offload: false
  tcp_enabled: true
  udp_enabled: false
  icmp_enabled: false
  rules:
    - masks: "192.0.2.123/32"
      action: allow
      client_chain:
        address: "127.0.0.1:39771"
        protocol: {type: http}
    - masks: {any_destination: true}
      action: block
YAML
./shoes check test.yaml
./sk-echo "$3" &
echo_pid=$!
RUST_LOG=trace ./shoes --no-reload test.yaml >core.log 2>&1 &
core=$!
sleep 2
kill -0 "$core"
kill -0 "$echo_pid"
ip link show "$dev"
echo "rp_filter tun=$(cat /proc/sys/net/ipv4/conf/$dev/rp_filter) all=$(cat /proc/sys/net/ipv4/conf/all/rp_filter)"
( trap - EXIT; sleep 45; remove_rule ) </dev/null >/dev/null 2>&1 &
timer=$!
ip -4 route add "$dst/32" dev "$dev" table "$table"
ip -4 rule add pref 1364 from "$tun/32" to "$dst/32" lookup "$table"
./sk-echo "$3" check
ip -4 rule del pref 1364 from "$tun/32" to "$dst/32" lookup "$table"
back -I || echo 'return filter not installed'
out -I
ip -4 rule add pref "$prio" from "$client/32" to "$dst/32" iif "$lan" lookup "$table"
ip -4 route get "$dst" from "$client" iif "$lan" | grep "dev $dev" || echo 'route lookup unavailable'
echo 'READY baseline'
sleep 8
iptables -nvxL FORWARD | grep "$dev" || :
if [ "$mode" = baseline ]; then exit 0; fi
iptables -t nat -N SK_TEST_NAT
iptables -t nat -A SK_TEST_NAT -j ACCEPT
nat_test -I
echo 'READY isolated-nat'
sleep 8
iptables -t nat -nvxL SK_TEST_NAT
iptables -nvxL FORWARD | grep "$dev" || :
ip -4 rule add pref 23 from "$client/32" to "$dst/32" iif "$lan" lookup "$table"
echo 'READY isolated-policy'
sleep 8
iptables -nvxL FORWARD | grep "$dev" || :
echo "tun packets rx=$(cat /sys/class/net/$dev/statistics/rx_packets) tx=$(cat /sys/class/net/$dev/statistics/tx_packets)"
