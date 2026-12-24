#!/bin/sh
set -eu
app="$SK_PREFIX/sbin/shoes-keenetic"
sh "$SK_PREFIX/etc/init.d/S98shoes-keenetic" start
trap '"$app" shutdown || :' EXIT
python3 - <<'PY'
import json, subprocess, urllib.request, urllib.error
base='http://127.0.0.1:3636'
with subprocess.Popen(['./sk-web'],stdout=subprocess.PIPE,text=True) as server:
    try:
        token=server.stdout.readline().strip().split('#')[1]
        def call(route, action=None):
            data=json.dumps(dict(action=action)).encode() if action else None
            req=urllib.request.Request(base+'/api/'+route,data,{'Authorization':'Bearer '+token,'Origin':base,'Content-Type':'application/json'})
            with urllib.request.urlopen(req,timeout=20) as res:
                if res.status!=204:
                    return json.load(res)
        assert call('status')['Running']
        call('core','stop')
        assert not call('status')['Running']
        call('core','start')
        assert call('status')['Running']
        assert 'SOCKS5 ready' in call('logs')
        print('HTTP control passed')
    finally:
        server.terminate()
PY
