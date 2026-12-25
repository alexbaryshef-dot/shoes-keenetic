#!/bin/sh
# Run only in a fresh network namespace, with no external interfaces.
set -eu
[ "$(readlink /proc/self/ns/net)" != "$(readlink /proc/1/ns/net)" ]
[ "$(ls /sys/class/net)" = lo ] || [ "$(ip -o link show | wc -l)" = 1 ]
export SK_PREFIX=$1
echo_bin=$2
route=$PWD/frontend/route.sh
cd "$(mktemp -d)"
ip link set lo up
ip link add dummy0 type dummy
ip link set dummy0 up
ip addr add 198.18.11.1/24 dev dummy0
ip route add default dev dummy0
ip link add br0 type veth peer name client0
ip addr add 192.168.10.1/24 dev br0
ip link set br0 up
unshare --net sleep 60 &
ns=$!
worker= responder=
finish(){
    touch stop
    if [ -n "$worker" ]; then wait "$worker" || :; fi
    if [ -n "$responder" ]; then kill "$responder" || :; fi
    kill "$ns" || :
}
trap finish EXIT
sleep 1
[ "$(readlink /proc/$ns/ns/net)" != "$(readlink /proc/self/ns/net)" ]
ip link set client0 netns "$ns"
client(){ nsenter -t "$ns" -n "$@"; }
client ip link set client0 address 02:00:00:00:00:03
client ip addr add 192.168.10.3/24 dev client0
client ip link set client0 up
client ip route add default via 192.168.10.1
sysctl -qw net.ipv4.ip_forward=1
sysctl -qw net.ipv4.conf.all.rp_filter=0
sysctl -qw net.ipv4.conf.default.rp_filter=0
echo '9.9.9.9/32' >endpoints
cat >tun.yaml <<'YAML'
- device_name: sktrial
  address: '198.18.253.45'
  netmask: '255.255.255.255'
  segmentation_offload: false
  rules:
    - masks: '0.0.0.0/0'
      action: allow
      override_address: '127.0.0.1:39775'
      client_chain: direct
YAML
"$echo_bin" isolated xudp &
responder=$!
sh "$route" 192.168.10.3 '' 0 02:00:00:00:00:03 "$$" both &
worker=$!
for n in $(seq 1 10); do
    if [ -f ready ]; then break; fi
    sleep 1
done
cat stage
test -f ready
client python3 - <<'PY'
import socket
def udp(ip,port,expected):
    with socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as s:
        s.settimeout(1)
        s.sendto(b"SK-UDP-isolated",(ip,port))
        try:
            result=s.recv(128)
        except socket.timeout:
            result=None
        assert result==expected,(ip,port,result)
udp('1.1.1.1',443,b'SK-XUDP-isolated')
udp('8.8.8.8',8345,b'SK-XUDP-isolated')
udp('8.8.8.8',53,None)
udp('9.9.9.9',443,None)
udp('10.0.0.1',8080,None)
with socket.create_connection(('1.1.1.1',8443),timeout=4) as s:
    s.sendall(b'GET /check HTTP/1.0\r\nHost: local\r\n\r\n')
    assert b'SK-TUN-isolated' in s.makefile('rb').read()
PY
touch stop
wait "$worker"
worker=
test -f clean
if iptables -t mangle -S | grep SK_TRIAL4; then exit 1; fi
if ip rule show | grep 29637; then exit 1; fi
echo 'PASS device route, DNS, private network, proxy exclusions and cleanup'
