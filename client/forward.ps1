<#
.SYNOPSIS
    RouteBridge — локальный SSH-проброс до базы через сервер-ретранслятор.
.DESCRIPTION
    127.0.0.1:<LocalPort>  ->  (Server) 127.0.0.1:<RemotePort>
.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\client\forward.ps1
#>
[CmdletBinding()]
param(
    [string]$Server = '64.90.17.27',
    [string]$User = 'root',
    [int]$SshPort = 22,
    [int]$LocalPort = 13306,
    [int]$RemotePort = 23306
)

$ssh = Get-Command ssh -ErrorAction SilentlyContinue
if (-not $ssh) {
    throw 'ssh не найден в PATH (установите клиент OpenSSH).'
}

Write-Host "Проброс: 127.0.0.1:$LocalPort -> ($Server) 127.0.0.1:$RemotePort   [Ctrl+C — остановить]"
& $ssh.Source -N -T -o ExitOnForwardFailure=yes -o ServerAliveInterval=30 -o ServerAliveCountMax=3 `
    -p $SshPort -L "127.0.0.1:${LocalPort}:127.0.0.1:${RemotePort}" "${User}@${Server}"
