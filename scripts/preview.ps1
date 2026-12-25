# PowerShell 7.4+, Git for Windows, previously verified SSH host key.
param([Parameter(Mandatory)][string]$Bundle,[Parameter(Mandatory)][string]$Digest,
      [string]$Router='192.168.1.1',[int]$Port=222,[ValidateSet(3636,3637,3638)][int]$LocalPort=3636)
$ErrorActionPreference='Stop'
if ($PSVersionTable.PSVersion -lt [version]'7.4') { throw 'Requires PowerShell 7.4+' }
if ($Digest -notmatch '^[a-f0-9]{64}$' -or (Get-FileHash $Bundle).Hash -ne $Digest) { throw 'SHA256 mismatch' }
$ssh='C:\Program Files\Git\usr\bin\ssh.exe'
$nonce=[guid]::NewGuid().ToString('N')
$check=if($env:SK_TEST_CLIENT){'test'}else{'normal'}
$webPort=Get-Random -Minimum 37000 -Maximum 37500
$origin="http://127.0.0.1:$LocalPort"
$remote="set -- $Digest $nonce $check $webPort $LocalPort`n"+(Get-Content -Raw "$PSScriptRoot/preview.sh").Replace("`r","")
$folder=Split-Path (Resolve-Path $Bundle) -Parent
$leaf=Split-Path $Bundle -Leaf
$wrap=New-TemporaryFile
try {
    tar.exe -cf $wrap.FullName -C $folder $leaf
    if ($LASTEXITCODE) {throw 'tar failed'}
    tar.exe -xOf $wrap.FullName $leaf | & $ssh -T -o StrictHostKeyChecking=yes -o ExitOnForwardFailure=yes -L "127.0.0.1:${LocalPort}:127.0.0.1:$webPort" -p $Port "root@$Router" $remote | ForEach-Object {
        if ($_ -match ('^'+[regex]::Escape($origin)+'/#([0-9a-f]{64})$')) {
            $link=$_
            $auth=@{Authorization="Bearer $($Matches[1])"}
            Write-Host 'Ссылка для входа на 30 минут. Не пересылайте её.'
            Write-Host $link
            $base="$origin/api"
            try {
                $v=Invoke-RestMethod "$base/status" -Headers $auth -NoProxy -MaximumRedirection 0
                if (!$v.Running -or $v.Port -lt 39189 -or $v.Port -gt 39210) { throw 'Unexpected status' }
                Invoke-RestMethod "$base/core" -Method Post -Headers ($auth+@{Origin=$origin}) -ContentType application/json -Body '{"action":"restart"}' -NoProxy -MaximumRedirection 0 | Out-Null
                $new=Invoke-RestMethod "$base/status" -Headers $auth -NoProxy -MaximumRedirection 0
                if (!$new.Running -or $new.PID -eq $v.PID) {throw 'Restart failed'}
                "PASS: HTTP restart $($v.PID) -> $($new.PID)"
                function Invoke-PreviewCatalog($operation) {
                    Invoke-RestMethod "$base/catalog" -Method Post -Headers ($auth+@{Origin=$origin}) -ContentType application/json -Body ($operation | ConvertTo-Json -Compress) -NoProxy -MaximumRedirection 0
                }
                $test = Invoke-PreviewCatalog @{action='import';value='socks5://example.org:1080#Temporary'}
                $id = $test.servers[0].id
                if (!$id) { throw 'Import failed' }
                $selected = Invoke-PreviewCatalog @{action='select';id=$id}
                if ($selected.active -ne $id) { throw 'Select failed' }
                $direct = Invoke-PreviewCatalog @{action='select';id=''}
                if ($direct.active) { throw 'Direct failed' }
                $empty = Invoke-PreviewCatalog @{action='delete';id=$id}
                if ($empty.servers.Count -ne 0) { throw 'Cleanup failed' }
                'PASS: import, select, direct, delete'
                Start-Process $link
                if ($env:SK_TEST_CLIENT) {
                    $net=Invoke-RestMethod "$base/network" -Headers $auth -NoProxy -MaximumRedirection 0
                    $device=$net.LAN | Where-Object IP -eq $env:SK_TEST_CLIENT | Select-Object -First 1
                    if (!$device) {throw 'Device missing'}
                    function Invoke-RouteTest($action) {
                        Invoke-RestMethod "$base/route" -Method Post -Headers ($auth+@{Origin=$origin}) -ContentType application/json -Body (@{Action=$action;Client=$device.IP;MAC=$device.MAC;Protocol='both'}|ConvertTo-Json -Compress) -NoProxy -MaximumRedirection 0
                    }
                    try {
                        $trial=Invoke-RouteTest 'check'
                        if (!$trial.Ready) {throw 'Route missing'}
                        'PASS: route installed'
                        $udp=[Net.Sockets.UdpClient]::new()
                        try {
                            $udp.Connect('192.0.2.123',39772)
                            $udp.Client.ReceiveTimeout=4500
                            $bytes=[Text.Encoding]::ASCII.GetBytes("SK-UDP-$nonce")
                            $peer=[Net.IPEndPoint]::new([Net.IPAddress]::Any,0)
                            [void]$udp.Send($bytes,$bytes.Length)
                            $reply=[Text.Encoding]::ASCII.GetString($udp.Receive([ref]$peer))
                            if($reply -ceq "SK-XUDP-$nonce"){'PASS: UDP via VLESS'}else{'Unexpected UDP response'}
                        } catch {'UDP test failed'} finally {$udp.Dispose()}
                        $body=Invoke-RestMethod 'http://192.0.2.123:39772/check' -DisableKeepAlive -NoProxy -MaximumRedirection 0 -TimeoutSec 6
                        if ($body -eq "SK-TUN-$nonce") {'PASS: TCP via panel route'} else {'Unexpected response'}
                    } finally {
                        $end=Invoke-RouteTest 'stop'
                        $end.Note
                    }
                }
            } catch { Write-Output 'HTTP verification failed. Check SSH forwarding.' }
        } elseif ($_ -ne 'ping') {Write-Output $_}
    }
    if ($LASTEXITCODE) { throw 'SSH ended with error' }
} finally {Remove-Item -LiteralPath $wrap.FullName}
