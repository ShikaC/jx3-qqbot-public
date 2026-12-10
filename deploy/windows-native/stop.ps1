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
$venvRoot = Join-Path $repoRoot '.venv'
$dashboardPort = [int](Get-ConfigValue -Config $config -Key 'ASTRBOT_DASHBOARD_PORT' -Default '6185')
$onebotPort = [int](Get-ConfigValue -Config $config -Key 'ONEBOT_WS_PORT' -Default '6199')
$llWebuiPort = [int](Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_WEBUI_PORT' -Default '3080')

# 1) AstrBot 进程树
# AstrBot 是「astrbot.exe → python.exe → python.exe」的进程链，真正监听端口的是最里层，
# 所以必须按进程树杀，只杀顶层会留下仍在监听 6185/6199 的孤儿进程。
$targets = New-Object System.Collections.Generic.List[int]
$pidFile = Join-Path $PSScriptRoot '.astrbot.pid'
if (Test-Path -LiteralPath $pidFile) {
    $astrbotPid = [int](Get-Content -LiteralPath $pidFile -Raw)
    if (Get-Process -Id $astrbotPid -ErrorAction SilentlyContinue) {
        $targets.Add($astrbotPid)
    }
    [System.IO.File]::Delete($pidFile)
}

foreach ($proc in @(Get-CimInstance Win32_Process -Filter "Name='astrbot.exe'" -ErrorAction SilentlyContinue)) {
    if ($proc.ExecutablePath -and $proc.ExecutablePath.StartsWith($venvRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
        $targets.Add([int]$proc.ProcessId)
    }
}

foreach ($port in @($dashboardPort, $onebotPort)) {
    foreach ($listener in @(Get-ListeningProcess -Port $port)) {
        if ($listener.Path -and $listener.Path.StartsWith($venvRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
            $targets.Add([int]$listener.ProcessId)
        }
    }
}

foreach ($target in ($targets | Select-Object -Unique)) {
    if (-not (Get-Process -Id $target -ErrorAction SilentlyContinue)) { continue }
    & taskkill /PID $target /T /F | Out-Null
    Write-Host "Stopped AstrBot process tree (PID $target)."
}

# 2) LuckyLilliaBot 进程树
$llTargets = New-Object System.Collections.Generic.List[int]
$llPidFile = Join-Path $PSScriptRoot '.luckylillia.pid'
if (Test-Path -LiteralPath $llPidFile) {
    $llPid = [int](Get-Content -LiteralPath $llPidFile -Raw)
    if (Get-Process -Id $llPid -ErrorAction SilentlyContinue) {
        $llTargets.Add($llPid)
    }
    [System.IO.File]::Delete($llPidFile)
}
if ($llRoot -ne '' -and (Test-Path -LiteralPath $llRoot)) {
    foreach ($proc in @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)) {
        if ($proc.ExecutablePath -and $proc.ExecutablePath.StartsWith($llRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
            $llTargets.Add([int]$proc.ProcessId)
        } elseif ($proc.CommandLine -and $proc.CommandLine.IndexOf($llRoot, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
            $llTargets.Add([int]$proc.ProcessId)
        }
    }
}
foreach ($listener in @(Get-ListeningProcess -Port $llWebuiPort)) {
    if ($listener.Path -and $llRoot -ne '' -and $listener.Path.StartsWith($llRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
        $llTargets.Add([int]$listener.ProcessId)
    }
}
foreach ($target in ($llTargets | Select-Object -Unique)) {
    if (-not (Get-Process -Id $target -ErrorAction SilentlyContinue)) { continue }
    & taskkill /PID $target /T /F 2>$null | Out-Null
    Write-Host "Stopped LuckyLilliaBot process tree (PID $target)."
}
