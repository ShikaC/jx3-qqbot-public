[CmdletBinding()]
param(
    [string]$EnvFile
)

if ([string]::IsNullOrWhiteSpace($EnvFile)) {
    $EnvFile = Join-Path $PSScriptRoot '.env'
}

. (Join-Path $PSScriptRoot 'common.ps1')

$config = Read-DotEnv -Path $EnvFile
$repoRoot = Get-RepoRoot
$llRoot = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_ROOT' -Default (Join-Path $repoRoot '.runtime\luckylillia')
$astrbotRoot = Get-ConfigValue -Config $config -Key 'ASTRBOT_ROOT' -Default (Join-Path $repoRoot '.runtime\astrbot')
$dashboardPort = [int](Get-ConfigValue -Config $config -Key 'ASTRBOT_DASHBOARD_PORT' -Default '6185')
$onebotPort = [int](Get-ConfigValue -Config $config -Key 'ONEBOT_WS_PORT' -Default '6199')
$llWebuiHost = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_WEBUI_HOST' -Default '127.0.0.1'
$llWebuiPort = [int](Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_WEBUI_PORT' -Default '3080')

Write-Host '=== AstrBot（本机） ==='
$pidFile = Join-Path $PSScriptRoot '.astrbot.pid'
if (Test-Path -LiteralPath $pidFile) {
    $astrbotPid = Read-PidFile -Path $pidFile
    if ($null -eq $astrbotPid) {
        Write-Host 'pid file: invalid'
    } elseif (Get-Process -Id $astrbotPid -ErrorAction SilentlyContinue) {
        Write-Host "pid file: PID $astrbotPid (running)"
    } else {
        Write-Host "pid file: PID $astrbotPid (not running)"
    }
} else {
    Write-Host 'pid file: none'
}
Write-Host "root: $astrbotRoot"

foreach ($item in @(
    @{ Port = $dashboardPort; Label = 'Dashboard' },
    @{ Port = $onebotPort; Label = 'OneBot WS' }
)) {
    $listeners = @(Get-ListeningProcess -Port $item.Port)
    if ($listeners.Count -eq 0) {
        Write-Host "$($item.Label) $($item.Port): NOT listening"
        continue
    }
    foreach ($listener in $listeners) {
        Write-Host "$($item.Label) $($listener.Port): listening on $($listener.Address) (PID $($listener.ProcessId), $($listener.ProcessName))"
    }
}

Write-Host '=== LuckyLilliaBot（本机） ==='
Write-Host "root: $llRoot"
if (-not (Test-Path -LiteralPath $llRoot)) {
    Write-Host "LUCKYLILLIA_ROOT invalid: $llRoot"
} else {
    $procs = @(Get-LuckyLilliaProcesses -Root $llRoot)
    if ($procs.Count -gt 0) {
        $procs | Select-Object Name, ProcessId | Format-Table -AutoSize | Out-String | Write-Host
    } else {
        Write-Host 'LuckyLilliaBot is not running.'
    }
    $llListeners = @(Get-ListeningProcess -Port $llWebuiPort)
    if ($llListeners.Count -gt 0) {
        foreach ($listener in $llListeners) {
            Write-Host "WebUI: http://${llWebuiHost}:${llWebuiPort} (listening on $($listener.Address), PID $($listener.ProcessId), $($listener.ProcessName))"
        }
    } else {
        Write-Host "WebUI ${llWebuiPort}: NOT listening"
    }
}
