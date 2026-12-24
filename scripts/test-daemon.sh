#!/bin/sh
set -eu
export PATH="/opt/bin:/opt/sbin:/bin:/usr/bin"
app="$SK_PREFIX/sbin/shoes-keenetic"
init="$SK_PREFIX/etc/init.d/S98shoes-keenetic"
trap '"$app" shutdown || :' EXIT
sh "$init" start
"$app" status | grep running=true
"$app" stop
"$app" status | grep running=false
"$app" start
"$app" restart
if "$app" port 3636; then exit 1; fi
"$app" port 39188
"$app" status | grep 'running=true port=39188'
"$app" logs | grep 'SOCKS5 ready'
sh "$init" stop
sleep 1
sh "$init" start
"$app" status | grep 'running=true port=39188'
echo 'PASS: daemon'
