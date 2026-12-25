#Requires -Version 5.1
<#
.SYNOPSIS
    RouteBridge — установка службы frpc с автозапуском (Windows, планировщик задач).

.DESCRIPTION
    Промежуточный транспортный слой: машина с базой <-> сервер-ретранслятор <-> рабочая машина.
    Скрипт скачивает frpc, сверяет SHA-256, пишет конфигурацию и регистрирует задачу
    планировщика «RouteBridge» с триггером AtStartup (учётная запись SYSTEM).

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\install.ps1 -Token '<ТОКЕН>'
#>
[CmdletBinding()]
param(
    [string]$Token = $env:ROUTEBRIDGE_TOKEN,
    [string]$Server = '64.90.17.27',
    [int]$ServerPort = 7000,
    [int]$LocalPort = 3306,
    [int]$RemotePort = 23306,
    [string]$Name = 'eboot-mysql',
    [string]$Version = '0.72.1',
    [string]$InstallDir = (Join-Path $env:ProgramData 'RouteBridge'),
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

$TaskName = 'RouteBridge'
$frpcExe  = Join-Path $InstallDir 'frpc.exe'
$confFile = Join-Path $InstallDir 'frpc.toml'
$zipName  = "frp_${Version}_windows_amd64.zip"
$baseUrl  = "https://github.com/fatedier/frp/releases/download/v$Version"
$zipUrl   = "$baseUrl/$zipName"
$sumsUrl  = "$baseUrl/frp_sha256_checksums.txt"

function Get-IsAdmin {
    $identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if ([string]::IsNullOrWhiteSpace($Token)) {
    throw 'Укажите токен: -Token <ТОКЕН> или переменная окружения ROUTEBRIDGE_TOKEN.'
}
if (-not [Environment]::Is64BitOperatingSystem) {
    throw 'Нужна 64-разрядная Windows (windows_amd64).'
}

$escToken = $Token.Replace('\', '\\').Replace('"', '\"')
$confText = @"
# RouteBridge — конфигурация frpc (промежуточный слой до сервера-ретранслятора $Server)
serverAddr = "$Server"
serverPort = $ServerPort
loginFailExit = false

auth.method = "token"
auth.token = "$escToken"

transport.tls.enable = true

[[proxies]]
name = "$Name"
type = "tcp"
localIP = "127.0.0.1"
localPort = $LocalPort
remotePort = $RemotePort
"@

if ($DryRun) {
    Write-Host '== dry-run: действия =='
    Write-Host "  скачать $zipUrl"
    Write-Host "  установить $frpcExe"
    Write-Host "  записать $confFile"
    Write-Host "  зарегистрировать задачу планировщика $TaskName (AtStartup, SYSTEM) и запустить"
    Write-Host ''
    Write-Host "== dry-run: $confFile =="
    Write-Host $confText
    return
}

if (-not (Get-IsAdmin)) {
    throw 'Запустите PowerShell от имени администратора.'
}

New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null

$tmp = Join-Path $env:TEMP ('routebridge_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $tmp | Out-Null
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Write-Host "Скачиваю $zipUrl ..."
    Invoke-WebRequest -Uri $zipUrl -OutFile (Join-Path $tmp $zipName) -UseBasicParsing
    Invoke-WebRequest -Uri $sumsUrl -OutFile (Join-Path $tmp 'frp_sha256_checksums.txt') -UseBasicParsing

    $sumLine = Select-String -Path (Join-Path $tmp 'frp_sha256_checksums.txt') -Pattern ([regex]::Escape($zipName)) | Select-Object -First 1
    if (-not $sumLine) { throw 'В файле контрольных сумм нет записи для архива.' }
    $expected = ($sumLine.Line -split '\s+')[0].ToLowerInvariant()
    $actual   = (Get-FileHash -Algorithm SHA256 -Path (Join-Path $tmp $zipName)).Hash.ToLowerInvariant()
    if ($actual -ne $expected) { throw "Контрольная сумма не совпадает: $actual != $expected" }

    Expand-Archive -Path (Join-Path $tmp $zipName) -DestinationPath $tmp -Force
    $exe = Get-ChildItem -Path $tmp -Recurse -Filter 'frpc.exe' | Select-Object -First 1
    if (-not $exe) { throw 'В архиве не найден frpc.exe.' }
    Copy-Item -Path $exe.FullName -Destination $frpcExe -Force
} finally {
    Remove-Item -Path $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

[IO.File]::WriteAllText($confFile, $confText, (New-Object System.Text.UTF8Encoding($false)))
Write-Host "Конфигурация записана: $confFile"

$action    = New-ScheduledTaskAction -Execute $frpcExe -Argument "-c `"$confFile`""
$trigger   = New-ScheduledTaskTrigger -AtStartup
$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
$settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -StartWhenAvailable -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) `
    -ExecutionTimeLimit ([TimeSpan]::Zero)

Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger `
    -Principal $principal -Settings $settings -Force | Out-Null
Start-ScheduledTask -TaskName $TaskName
Start-Sleep -Seconds 2

Get-ScheduledTask -TaskName $TaskName | Select-Object TaskName, State | Format-List
Write-Host "Готово. Задача планировщика $TaskName зарегистрирована (AtStartup, SYSTEM) и запущена."
Write-Host 'Проверка: Get-ScheduledTaskInfo -TaskName RouteBridge'
Write-Host "Проверка на ретрансляторе: ss -ltnp | grep $RemotePort"
