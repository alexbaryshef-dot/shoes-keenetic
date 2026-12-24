#!/bin/sh
set -eu
app="$SK_PREFIX/sbin/shoes-keenetic"
sh "$SK_PREFIX/etc/init.d/S98shoes-keenetic" start
trap '"$app" shutdown || :' EXIT
python3 - <<'PY'
import json, subprocess, urllib.request, urllib.error, socket
base='http://127.0.0.1:3636'
with subprocess.Popen(['./sk-web'],stdout=subprocess.PIPE,text=True) as server:
    try:
        token=server.stdout.readline().strip().split('#')[1]
        def call(route, action=None):
            data=json.dumps(action if isinstance(action,dict) else dict(action=action)).encode() if action else None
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
        with socket.socket() as upstream:
            upstream.bind(('127.0.0.1',0))
            upstream.listen()
            upstream.settimeout(6)
            url='http://127.0.0.1:'+str(upstream.getsockname()[1])
            row=call('catalog',dict(action='import',value=url))['servers'][0]
            call('catalog',dict(action='select',id=row['id']))
            with socket.create_connection(('127.0.0.1',call('status')['Port']),timeout=5) as s:
                s.sendall(bytes([5,1,0]))
                assert s.recv(2,socket.MSG_WAITALL)==bytes([5,0])
                s.sendall(bytes([5,1,0,3,11])+b'example.org'+bytes([1,187]))
                conn,_=upstream.accept()
                with conn:
                    conn.settimeout(3)
                    assert b'CONNECT example.org:443 ' in conn.recv(4096)
                    conn.sendall(b'HTTP/1.1 200 OK\r\n\r\n')
                    assert s.recv(2,socket.MSG_WAITALL)==bytes([5,0])
            call('catalog',dict(action='select',id=''))
            call('catalog',dict(action='delete',id=row['id']))
        print('HTTP control passed')
    finally:
        server.terminate()
PY
