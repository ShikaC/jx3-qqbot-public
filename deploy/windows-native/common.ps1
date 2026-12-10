Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Read-DotEnv {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Missing config file: $Path. Copy .env.example to .env and fill it in."
    }

    # Windows PowerShell 5.1 默认把无 BOM 文件按 ANSI 读，中文会乱码。
    $text = [System.IO.File]::ReadAllText(
        (Resolve-Path -LiteralPath $Path).Path,
        (New-Object System.Text.UTF8Encoding($false))
    )
    $map = @{}
    foreach ($line in ($text -split "`r?`n")) {
        $trimmed = $line.Trim()
        if ($trimmed -eq '' -or $trimmed.StartsWith('#')) { continue }
        $index = $trimmed.IndexOf('=')
        if ($index -lt 1) { continue }
        $key = $trimmed.Substring(0, $index).Trim()
        $value = $trimmed.Substring($index + 1).Trim()
        $map[$key] = $value
    }
    return $map
}

function Get-ConfigValue {
    param(
        [Parameter(Mandatory = $true)][hashtable]$Config,
        [Parameter(Mandatory = $true)][string]$Key,
        [string]$Default = ''
    )

    if ($Config.ContainsKey($Key) -and $Config[$Key] -ne '') { return $Config[$Key] }
    return $Default
}

function Write-JsonFile {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)]$Value
    )

    $json = $Value | ConvertTo-Json -Depth 12
    $encoding = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $json, $encoding)
}

function Get-PortListener {
    param([Parameter(Mandatory = $true)][int]$Port)

    return Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue
}

function Get-RepoRoot {
    # deploy/windows-native -> 仓库根目录
    return (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
}

function Get-DirectoryPrefix {
    param([Parameter(Mandatory = $true)][string]$Path)

    return ([System.IO.Path]::GetFullPath($Path).TrimEnd('\', '/') + '\')
}

function Read-PidFile {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    try {
        $raw = (Get-Content -LiteralPath $Path -Raw -ErrorAction Stop)
        if ($null -eq $raw) { return $null }
        $parsed = 0
        if ([int]::TryParse($raw.Trim(), [ref]$parsed) -and $parsed -gt 0) {
            return $parsed
        }
    } catch {
        return $null
    }
    return $null
}

function Get-LuckyLilliaProcesses {
    param([Parameter(Mandatory = $true)][string]$Root)

    if ([string]::IsNullOrWhiteSpace($Root) -or -not (Test-Path -LiteralPath $Root)) {
        return @()
    }
    $rootPrefix = Get-DirectoryPrefix -Path $Root
    $runtimeNames = @('LuckyLillia.exe', 'LuckyLillia-CLI.exe', 'node.exe', 'llbot.exe')
    $matched = New-Object System.Collections.Generic.List[object]
    foreach ($proc in @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)) {
        if ($null -eq $proc -or [int]$proc.ProcessId -eq $PID) { continue }
        $exeMatch = $proc.ExecutablePath -and $proc.ExecutablePath.StartsWith($rootPrefix, [System.StringComparison]::OrdinalIgnoreCase)
        $cmdMatch = (-not $exeMatch) -and
            ($proc.Name -in $runtimeNames) -and
            $proc.CommandLine -and
            ($proc.CommandLine.IndexOf($rootPrefix, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)
        if ($exeMatch -or $cmdMatch) {
            $matched.Add($proc)
        }
    }
    return @($matched.ToArray())
}

function Test-LocalPort {
    # 只做一次 TCP 连接探测。比 Get-NetTCPConnection 快得多，适合轮询。
    param(
        [Parameter(Mandatory = $true)][int]$Port,
        [int]$TimeoutMs = 800
    )

    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $async = $client.BeginConnect('127.0.0.1', $Port, $null, $null)
        if (-not $async.AsyncWaitHandle.WaitOne($TimeoutMs)) { return $false }
        $client.EndConnect($async)
        return $true
    } catch {
        return $false
    } finally {
        $client.Close()
    }
}

function Get-ListeningProcess {
    param([Parameter(Mandatory = $true)][int]$Port)

    $result = @()
    foreach ($listener in @(Get-PortListener -Port $Port)) {
        $proc = Get-CimInstance Win32_Process -Filter "ProcessId=$($listener.OwningProcess)" -ErrorAction SilentlyContinue
        $name = '?'
        $path = ''
        if ($proc) {
            $name = $proc.Name
            $path = $proc.ExecutablePath
        }
        $result += [pscustomobject]@{
            Port        = $Port
            Address     = $listener.LocalAddress
            ProcessId   = $listener.OwningProcess
            ProcessName = $name
            Path        = $path
        }
    }
    return $result
}

function Sync-AstrBotOneBotConfig {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Token,
        [int]$Port = 6199
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        Write-Warning "AstrBot config not found; start AstrBot once, then rerun: $Path"
        return
    }

    $utf8Bom = New-Object System.Text.UTF8Encoding($true)
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $text = [System.IO.File]::ReadAllText($Path, $utf8Bom)
    $config = $text | ConvertFrom-Json
    $changed = $false

    foreach ($platform in @($config.platform)) {
        if ($platform.type -ne 'aiocqhttp' -and $platform.id -ne 'aiocqhttp') {
            continue
        }
        if ($platform.enable -ne $true) {
            $platform.enable = $true
            $changed = $true
        }
        if ($platform.ws_reverse_host -ne '127.0.0.1') {
            $platform.ws_reverse_host = '127.0.0.1'
            $changed = $true
        }
        if ([int]$platform.ws_reverse_port -ne $Port) {
            $platform.ws_reverse_port = $Port
            $changed = $true
        }
        if ($platform.ws_reverse_token -ne $Token) {
            $platform.ws_reverse_token = $Token
            $changed = $true
        }
    }

    if ($changed) {
        $json = $config | ConvertTo-Json -Depth 100
        [System.IO.File]::WriteAllText($Path, $json, $utf8NoBom)
        Write-Host "AstrBot OneBot config synced: $Path"
    }
}
