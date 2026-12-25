#!/bin/sh
set -eu
umask 077
export PATH=/opt/bin:/opt/sbin:/bin:/usr/bin
SK_PREFIX=$(mktemp -d /opt/sk-panel.XXXXXX)
export SK_PREFIX
cd "$SK_PREFIX"
web= responder=
cleanup() {
    trap - EXIT INT TERM HUP
    for d in "$SK_PREFIX"/trial-*; do
        if [ -d "$d" ]; then touch "$d/stop"; sleep 4; fi
    done
    if [ -n "$responder" ]; then kill "$responder" 2>/dev/null || :; fi
    rm -f sk-echo
    if [ -n "$web" ]; then kill "$web" 2>/dev/null || :; fi
    if [ -S var/shoes-keenetic/control ]; then ./sbin/shoes-keenetic shutdown || return; fi
    sleep 1
    rm -f etc/shoes-keenetic/catalog.json etc/shoes-keenetic/catalog.new etc/shoes-keenetic/active.rules etc/shoes-keenetic/next.rules
    rm -f package.tar shoes shoes-keenetic sk-web S98shoes-keenetic bin/shoes sbin/shoes-keenetic etc/init.d/S98shoes-keenetic etc/shoes-keenetic/port etc/shoes-keenetic/port.new var/shoes-keenetic/lock var/shoes-keenetic/events var/shoes-keenetic/events.old var/shoes-keenetic/candidate.yaml
    rmdir etc/init.d etc/shoes-keenetic etc var/shoes-keenetic var bin sbin 2>/dev/null || :
    rmdir "$SK_PREFIX"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP PIPE
cat >package.tar
echo "$1  package.tar" | sha256sum -c -
tar xf package.tar
mkdir -p etc/init.d etc/shoes-keenetic bin sbin
mv shoes bin/
mv shoes-keenetic sbin/
chmod 700 bin/shoes sbin/shoes-keenetic sk-web
mv S98shoes-keenetic etc/init.d/
busy(){
    hex=$(printf '%04X' "$1")
    awk -v p=":$hex" '$4=="0A" && index($2,p){found=1} END{exit !found}' /proc/net/tcp /proc/net/tcp6
}
port=39189
while busy "$port"; do
    echo "Port $port already occupied"
    port=$((port+1))
    [ "$port" -le 39210 ] || exit 1
done
echo "$port" >etc/shoes-keenetic/port
if busy "$4"; then echo 'Web port busy'; exit 1; fi
export SK_WEB_PORT="$4"
export SK_LOCAL_PORT="$5"
export SK_PREVIEW=1
if ! sh etc/init.d/S98shoes-keenetic start; then
    echo 'Daemon startup failed'
    cat var/shoes-keenetic/events || :
    bin/shoes check var/shoes-keenetic/candidate.yaml 2>&1 || :
    exit 1
fi
echo 'Local SOCKS ready'
if [ "$3" = test ] && [ -f ./sk-echo ]; then
    chmod 700 sk-echo
    export SK_TRACE_TEST=1
    ./sk-echo "$2" xudp &
    responder=$!
    sleep 1
    kill -0 "$responder"
fi
./sk-web &
web=$!
for n in $(seq 1 360); do
    sleep 5
    kill -0 "$web" || exit 1
    echo ping || exit 1
done
