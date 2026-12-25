param([Parameter(Mandatory)][string]$Bundle,[Parameter(Mandatory)][string]$Digest,[Parameter(Mandatory)][string]$SourceIP,[switch]$Baseline)
$ErrorActionPreference='Stop'
if($PSVersionTable.PSVersion -lt [version]'7.4' -or (Get-FileHash $Bundle).Hash -ne $Digest -or $Digest -notmatch '^[0-9a-f]{64}$' -or $SourceIP -notmatch '^192\.168\.1\.\d{1,3}$'){throw 'Invalid settings'}
$nonce=[guid]::NewGuid().ToString('N')
$mode=if($Baseline){'baseline'}else{'compare'}
$remote="set -- $Digest $SourceIP $nonce $mode`n"+(Get-Content -Raw "$PSScriptRoot/probe.sh").Replace("`r","")
$wrap=New-TemporaryFile
$passed=$false
$removed=$false
$stage=''
try{
 tar.exe -cf $wrap.FullName -C (Split-Path (Resolve-Path $Bundle) -Parent) (Split-Path $Bundle -Leaf)
 if($LASTEXITCODE){throw 'Archive error'}
 tar.exe -xOf $wrap.FullName (Split-Path $Bundle -Leaf) | & 'C:\Program Files\Git\usr\bin\ssh.exe' -T -o StrictHostKeyChecking=yes -p 222 root@192.168.1.1 $remote | ForEach-Object {
  $_
  if($_ -eq 'PASS: policy, route and TUN removed'){$removed=$true}
  if($_ -like 'READY *'){
   $stage=$_
   try{
    $body=Invoke-RestMethod -Uri 'http://192.0.2.123:39772/check' -DisableKeepAlive -NoProxy -MaximumRedirection 0 -TimeoutSec 5
    if($body -eq "SK-TUN-$nonce"){if($Baseline -or $stage -eq 'READY isolated-nat'){$passed=$true};'PASS: LAN to Shoes TCP'}else{'Unexpected response'}
   }catch{'TCP test unsuccessful'}
  }
 }
 "SSH exit $LASTEXITCODE"
 if($LASTEXITCODE -ne 0 -or !$removed -or !$passed){throw 'TUN test or cleanup not confirmed'}
}finally{Remove-Item -LiteralPath $wrap.FullName}
