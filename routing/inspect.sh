#!/bin/sh
# Read-only. Keep endpoint addresses, comments, keys and process arguments out.
PATH=/opt/bin:/opt/sbin:/bin:/usr/bin
export PATH
echo 'IPv4 policy (addresses redacted)'
ip -4 rule show | sed -E 's/([0-9]{1,3}\.){3}[0-9]{1,3}/IP/g'
echo 'Defaults and tun routes'
ip -4 route show table all | awk '/^default |dev (tun|awg|wg|sb|sing)|^local 0.0.0.0\/0/ {
    d="-";t="main";for(i=1;i<NF;i++){if($i=="dev")d=$(i+1);if($i=="table")t=$(i+1)}
    print "kind=" ($1=="default"?"default":($1=="local"?"local":"prefix")), "dev=" d, "table=" t
}' | sort -u
for table in mangle nat; do
    echo "$table rules (order preserved)"
    iptables -t "$table" -S | awk '$1=="-A" {
        out=$2
        for(i=3;i<NF;i++){
            if ($i=="-j"||$i=="-g"||$i=="-i"||$i=="-o"||$i=="-p"||$i=="--mark"||$i=="--set-xmark"||$i=="--set-mark"||$i=="--tproxy-mark"||$i=="--on-port")out=out" "$i" "$(i+1)
            if ($i=="-s"||$i=="-d")out=out" "$i" [address]"
            if ($i=="--match-set")out=out" [ipset]"
        }
        print out
    }' | head -n 120
done
echo 'Relevant interface names'
ls /sys/class/net | grep -Ei 'tun|wg|sing|br[0-9]' || :
echo 'Relevant service names'
ls /opt/etc/init.d | grep -Ei 'awg|sing|proxy|xkeen|magitr|vpn' || :
echo 'Route lookup per mark for test destination'
client=${SSH_CONNECTION%% *}
case "$client" in 192.168.*)
    for mark in $(ip -4 rule show | awk '{for(i=1;i<NF;i++) if($i=="fwmark"){split($(i+1),a,"/");print a[1]}}' | sort -u | head -n 20); do
        ip -4 route get 192.0.2.123 from "$client" iif br0 mark "$mark" 2>/dev/null | awk -v m="$mark" 'NR==1 {for(i=1;i<NF;i++)if($i=="dev")print m, $(i+1)}'
    done ;;
esac
