$ErrorActionPreference = 'Stop'
$address = Read-Host 'Entware SSH host [192.168.1.1]'
if (!$address) { $address = '192.168.1.1' }
$port = [int](Read-Host 'Entware SSH port')
$login = Read-Host 'Entware user [root]'
if (!$login) { $login = 'root' }
if ($address -notmatch '^[a-zA-Z0-9][a-zA-Z0-9.-]*$' -or $login -notmatch '^[a-zA-Z0-9_][a-zA-Z0-9_-]*$' -or $port -lt 1 -or $port -gt 65535) { throw 'Invalid SSH settings' }
$ssh = Get-Command ssh.exe -ErrorAction SilentlyContinue
if ($ssh) { $client = $ssh.Source } else { $client = 'C:\Program Files\Git\usr\bin\ssh.exe' }
$probe = (Get-Content -Raw "$PSScriptRoot/probe.sh").Replace("`r","")
& $client -T -p $port "$login@$address" $probe
if ($LASTEXITCODE) { throw 'SSH probe failed' }
Read-Host 'Press Enter to close'
