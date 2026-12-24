#!/bin/sh
set -eu
umask 077
export PATH=/opt/bin:/opt/sbin:/bin:/usr/bin
SK_PREFIX=$(mktemp -d /opt/sk-panel.XXXXXX)
export SK_PREFIX
cd "$SK_PREFIX"
web=
cleanup() {
    trap - EXIT INT TERM HUP
    if [ -n "$web" ]; then kill "$web" 2>/dev/null || :; fi
    if [ -S var/shoes-keenetic/control ]; then ./sbin/shoes-keenetic shutdown || return; fi
    sleep 1
    rm -f etc/shoes-keenetic/catalog.json etc/shoes-keenetic/catalog.new etc/shoes-keenetic/active.rules etc/shoes-keenetic/next.rules
    rm -f package.tar shoes shoes-keenetic sk-web S98shoes-keenetic bin/shoes sbin/shoes-keenetic etc/init.d/S98shoes-keenetic etc/shoes-keenetic/port etc/shoes-keenetic/port.new var/shoes-keenetic/lock var/shoes-keenetic/events var/shoes-keenetic/events.old var/shoes-keenetic/candidate.yaml
    rmdir etc/init.d etc/shoes-keenetic etc var/shoes-keenetic var bin sbin 2>/dev/null || :
    rmdir "$SK_PREFIX"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
cat >package.tar
echo "$1  package.tar" | sha256sum -c -
tar xf package.tar
mkdir -p etc/init.d etc/shoes-keenetic bin sbin
mv shoes bin/
mv shoes-keenetic sbin/
chmod 700 bin/shoes sbin/shoes-keenetic sk-web
mv S98shoes-keenetic etc/init.d/
echo 39189 >etc/shoes-keenetic/port
export SK_PREVIEW=1
if ! sh etc/init.d/S98shoes-keenetic start; then
    echo 'Daemon startup failed'
    cat var/shoes-keenetic/events || :
    bin/shoes check var/shoes-keenetic/candidate.yaml 2>&1 || :
    exit 1
fi
echo 'Local SOCKS ready'
./sk-web &
web=$!
for n in $(seq 1 360); do
    sleep 5
    kill -0 "$web" || exit 1
    echo ping || exit 1
done
