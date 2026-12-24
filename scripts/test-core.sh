#!/bin/sh
set -eu
umask 077
dir=$(mktemp -d /opt/sk-test.XXXXXX)
cd "$dir"
pid=
cleanup() {
    if [ -n "$pid" ]; then
        kill "$pid" 2>/dev/null || :
        wait "$pid" || :
    fi
    rm -f ./shoes ./test.yaml ./core.log
    rmdir "$dir"
}
trap cleanup EXIT
trap 'exit 1' HUP TERM INT
cat > shoes
echo '3b5a6c7c6a89dded7b4aed52d0f4250615ff5a6f233e397c890fab617f877b42  shoes' | sha256sum -c -
chmod 700 shoes
./shoes --version
printf '%s\n' '- address: "127.0.0.1:39187"' '  protocol:' '    type: socks' > test.yaml
./shoes check test.yaml
./shoes test.yaml >core.log 2>&1 &
pid=$!
sleep 2
if ! kill -0 "$pid"; then cat core.log; exit 1; fi
inode=$(awk '$2=="0100007F:9913" && $4=="0A" {print $10}' /proc/net/tcp)
[ -n "$inode" ] && ls -l "/proc/$pid/fd" | grep -Fq "socket:[$inode]" || { cat core.log; exit 1; }
echo 'PASS: Shoes owns loopback listener'
