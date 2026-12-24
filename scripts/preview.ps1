# PowerShell 7.4+, Git for Windows, previously verified SSH host key.
param([Parameter(Mandatory)][string]$Bundle,[Parameter(Mandatory)][string]$Digest,
      [string]$Router='192.168.1.1',[int]$Port=222)
$ErrorActionPreference='Stop'
if ($PSVersionTable.PSVersion -lt [version]'7.4') { throw 'Requires PowerShell 7.4+' }
if ($Digest -notmatch '^[a-f0-9]{64}$' -or (Get-FileHash $Bundle).Hash -ne $Digest) { throw 'SHA256 mismatch' }
$ssh='C:\Program Files\Git\usr\bin\ssh.exe'
$remote="set -- $Digest`n"+(Get-Content -Raw "$PSScriptRoot/preview.sh").Replace("`r","")
$folder=Split-Path (Resolve-Path $Bundle) -Parent
$leaf=Split-Path $Bundle -Leaf
$wrap=New-TemporaryFile
try {
    tar.exe -cf $wrap.FullName -C $folder $leaf
    if ($LASTEXITCODE) {throw 'tar failed'}
    tar.exe -xOf $wrap.FullName $leaf | & $ssh -T -o StrictHostKeyChecking=yes -o ExitOnForwardFailure=yes -L 127.0.0.1:3636:127.0.0.1:3636 -p $Port "root@$Router" $remote | ForEach-Object {
        if ($_ -match '^http://127\.0\.0\.1:3636/#([0-9a-f]{64})$') {
            $link=$_
            $auth=@{Authorization="Bearer $($Matches[1])"}
            Write-Host 'Ссылка для входа на 30 минут. Не пересылайте её.'
            Write-Host $link
            $base='http://127.0.0.1:3636/api'
            try {
                $v=Invoke-RestMethod "$base/status" -Headers $auth -NoProxy -MaximumRedirection 0
                if (!$v.Running -or $v.Port -ne 39187) { throw 'Unexpected status' }
                Invoke-RestMethod "$base/core" -Method Post -Headers ($auth+@{Origin='http://127.0.0.1:3636'}) -ContentType application/json -Body '{"action":"restart"}' -NoProxy -MaximumRedirection 0 | Out-Null
                $new=Invoke-RestMethod "$base/status" -Headers $auth -NoProxy -MaximumRedirection 0
                if (!$new.Running -or $new.PID -eq $v.PID) {throw 'Restart failed'}
                "PASS: HTTP restart $($v.PID) -> $($new.PID)"
                Start-Process $link
            } catch { Write-Output 'HTTP verification failed. Check SSH forwarding.' }
        } elseif ($_ -ne 'ping') {Write-Output $_}
    }
    if ($LASTEXITCODE) { throw 'SSH ended with error' }
} finally {Remove-Item -LiteralPath $wrap.FullName}
