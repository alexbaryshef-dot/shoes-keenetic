$ErrorActionPreference = 'Stop'
Write-Host 'Пароль вводите только при запросе SSH password. Первые три поля видны на экране.'
do {
    $address = (Read-Host '1/3 Адрес роутера, Enter для 192.168.1.1').Trim()
    if (!$address) { $address = '192.168.1.1' }
} until ($address -match '^[a-zA-Z0-9][a-zA-Z0-9.-]*$')
while ($true) {
    $value = (Read-Host '2/3 Номер порта SSH Entware, только цифры (например 222 или 22)').Trim()
    if ($value -match '^[0-9]{1,5}$' -and [int]$value -ge 1 -and [int]$value -le 65535) {
        $port = [int]$value
        break
    }
    Write-Warning 'Введите число от 1 до 65535. Логин будет запрошен отдельно.'
}
do {
    $login = (Read-Host '3/3 Логин Entware, Enter для root').Trim()
    if (!$login) { $login = 'root' }
} until ($login -match '^[a-zA-Z0-9_][a-zA-Z0-9_-]*$')
$ssh = Get-Command ssh.exe -ErrorAction SilentlyContinue
if ($ssh) { $client = $ssh.Source } else { $client = 'C:\Program Files\Git\usr\bin\ssh.exe' }
$probe = (Get-Content -Raw "$PSScriptRoot/probe.sh").Replace("`r","")
& $client -T -p $port "$login@$address" $probe
if ($LASTEXITCODE) { throw 'SSH probe failed' }
Write-Host 'Диагностика завершена.'
