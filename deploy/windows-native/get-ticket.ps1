<#
    从已开启 Root 的安卓模拟器提取《剑网3推栏》ticket

    适用场景：
      仅在使用「战绩」「名剑排行」「名剑统计」「资历排行」「在线」等需要
      推栏 ticket 的指令时需要本脚本；绝大多数查询不配置 ticket 也可正常使用。

    使用前准备（请先完成）：
      1. 在电脑上安装安卓模拟器（如 MuMu、雷电等），并在模拟器设置中开启 Root 权限；
      2. 在模拟器内安装并登录《剑网3推栏》APP（强烈建议使用小号，避免与手机大号互相顶号）；
      3. 运行本脚本提取 ticket，写入插件配置或复制到剪贴板；
      4. 提取完成后直接关闭模拟器窗口即可，切勿在推栏内点击「退出登录」，
         也不要在手机上登录同一小号，否则已提取的 ticket 会立即失效。

    用法示例：
      powershell -ExecutionPolicy Bypass -File .\deploy\windows-native\get-ticket.ps1
      powershell -ExecutionPolicy Bypass -File .\deploy\windows-native\get-ticket.ps1 -WriteConfig -SkipPrompt
#>

[CmdletBinding()]
param(
    [string]$EnvFile,
    [string]$AdbPath,
    [string]$Serial,
    [switch]$WriteConfig,
    [switch]$NoWriteConfig,
    [switch]$NoClipboard,
    [switch]$ShowPlaintext,
    [switch]$SkipPrompt
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$env:PYTHONIOENCODING = 'utf-8'
try {
    [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
} catch {
    # 输出被重定向时设置可能失败，忽略即可
}

if ([string]::IsNullOrWhiteSpace($EnvFile)) {
    $EnvFile = Join-Path $PSScriptRoot '.env'
}
$EnvFile = [System.IO.Path]::GetFullPath($EnvFile)

. (Join-Path $PSScriptRoot 'common.ps1')

$repoRoot = Get-RepoRoot
$venvPython = Join-Path $repoRoot '.venv\Scripts\python.exe'
$tuilanPackage = 'com.seasun.tech.woh.jx3companion'

function Write-Step {
    param([Parameter(Mandatory = $true)][string]$Text)
    Write-Host ''
    Write-Host "== $Text ==" -ForegroundColor Cyan
}

function Show-PrecheckNotice {
    Write-Host '============================================================' -ForegroundColor Cyan
    Write-Host '  剑网 3 推栏 Ticket 提取脚本（安卓模拟器方式）' -ForegroundColor Cyan
    Write-Host '============================================================' -ForegroundColor Cyan
    Write-Host ''
    Write-Host '使用前请先确认以下准备：' -ForegroundColor Yellow
    Write-Host '  1. 已启动安卓模拟器（推荐 MuMu / 雷电等），并在模拟器设置中开启 Root 权限；'
    Write-Host '  2. 已在模拟器中安装并登录《剑网3推栏》APP（强烈建议使用小号，避免与手机大号互顶）；'
    Write-Host '  3. 本脚本只读取本机模拟器内的登录缓存，不联网、不消耗 JX3API 次数。'
    Write-Host ''
    Write-Host '安全提醒：' -ForegroundColor Yellow
    Write-Host '  - ticket 等同于推栏登录态，请勿截图、转发或提交到 Git；'
    Write-Host '  - 提取完成后直接关闭模拟器即可，切勿在推栏里点击「退出登录」。'
    Write-Host ''
}

function Find-AdbExecutable {
    param([string]$ExplicitPath)

    if (-not [string]::IsNullOrWhiteSpace($ExplicitPath)) {
        if (-not (Test-Path -LiteralPath $ExplicitPath -PathType Leaf)) {
            throw "指定的 adb.exe 不存在：$ExplicitPath"
        }
        return (Resolve-Path -LiteralPath $ExplicitPath).Path
    }

    $candidates = New-Object System.Collections.Generic.List[string]

    # 1. 从当前运行中的常见安卓模拟器进程推断 adb.exe 位置
    $emuProcs = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match 'MuMu|Nemu|dnplayer|Ld9Box|Nox|HD-Player' }
    foreach ($proc in @($emuProcs)) {
        if (-not $proc.ExecutablePath) { continue }
        $dir = Split-Path -Parent $proc.ExecutablePath
        $parent = Split-Path -Parent $dir
        $grandParent = if ($parent) { Split-Path -Parent $parent } else { $null }
        foreach ($rel in @(
            (Join-Path $dir 'adb.exe'),
            (Join-Path $parent 'adb.exe'),
            (Join-Path $parent 'shell\adb.exe'),
            (Join-Path $parent 'nx_main\adb.exe')
        )) {
            if ($rel) { $candidates.Add($rel) }
        }
        if ($grandParent) {
            $candidates.Add((Join-Path $grandParent 'nx_main\adb.exe'))
            $candidates.Add((Join-Path $grandParent 'shell\adb.exe'))
        }
    }

    # 2. 常见默认安装路径（遍历本地磁盘根路径）
    $drives = Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue |
        Where-Object { $_.Root -match '^[A-Z]:\\$' } |
        Select-Object -ExpandProperty Root
    $relativePaths = @(
        'Program Files\Netease\MuMuPlayer-12.0\shell\adb.exe',
        'Program Files\Netease\MuMu Player 12\nx_main\adb.exe',
        'Program Files\Netease\MuMu Player 12\shell\adb.exe',
        'MuMu Player 12\nx_main\adb.exe',
        'MuMu Player 12\shell\adb.exe',
        'Program Files\Netease\MuMuPlayerGlobal-12.0\shell\adb.exe',
        'leidian\LDPlayer9\adb.exe',
        'LDPlayer\LDPlayer9\adb.exe'
    )
    foreach ($drive in $drives) {
        foreach ($rel in $relativePaths) {
            $candidates.Add((Join-Path $drive $rel))
        }
    }

    # 3. 系统 PATH 中的 adb
    $cmdAdb = Get-Command adb.exe -ErrorAction SilentlyContinue
    if ($cmdAdb) { $candidates.Add($cmdAdb.Source) }

    foreach ($path in ($candidates | Select-Object -Unique)) {
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            return $path
        }
    }
    return ''
}

function Resolve-AdbDevice {
    param(
        [Parameter(Mandatory = $true)][string]$AdbExe,
        [string]$PreferredSerial
    )

    & $AdbExe start-server | Out-Null
    Start-Sleep -Seconds 2

    if (-not [string]::IsNullOrWhiteSpace($PreferredSerial)) {
        if ($PreferredSerial -match '^\d+\.\d+\.\d+\.\d+:\d+$') {
            & $AdbExe connect $PreferredSerial *> $null
        }
        return $PreferredSerial
    }

    $online = @(& $AdbExe devices | Select-String '\tdevice$')
    if ($online.Count -eq 0) {
        # 尝试常见模拟器本地 ADB 端口（MuMu 12 / MuMu 6 / 雷电 / 夜神）
        foreach ($port in @(16384, 16416, 7555, 5555, 62001)) {
            & $AdbExe connect "127.0.0.1:$port" *> $null
        }
        Start-Sleep -Seconds 1
        $online = @(& $AdbExe devices | Select-String '\tdevice$')
    }

    if ($online.Count -eq 0) {
        throw '未检测到已启动的安卓模拟器设备。请确认模拟器已开机，或用 -Serial 指定设备地址（如 127.0.0.1:16384）。'
    }
    return ($online[0].Line -split '\s+')[0]
}

function Find-PythonRuntime {
    if (Test-Path -LiteralPath $venvPython -PathType Leaf) {
        return [pscustomobject]@{ Exe = $venvPython; Prefix = @() }
    }
    $py = Get-Command py.exe -ErrorAction SilentlyContinue
    if ($py) {
        foreach ($arg in @('-3.12', '-3')) {
            $prev = $ErrorActionPreference
            $ErrorActionPreference = 'SilentlyContinue'
            try {
                & $py.Source $arg -c "import sqlite3" *> $null
                $ok = ($LASTEXITCODE -eq 0)
            } finally {
                $ErrorActionPreference = $prev
            }
            if ($ok) { return [pscustomobject]@{ Exe = $py.Source; Prefix = @($arg) } }
        }
    }
    foreach ($name in @('python.exe', 'python3.exe')) {
        $cmd = Get-Command $name -ErrorAction SilentlyContinue
        if (-not $cmd) { continue }
        $prev = $ErrorActionPreference
        $ErrorActionPreference = 'SilentlyContinue'
        try {
            & $cmd.Source -c "import sqlite3" *> $null
            $ok = ($LASTEXITCODE -eq 0)
        } finally {
            $ErrorActionPreference = $prev
        }
        if ($ok) { return [pscustomobject]@{ Exe = $cmd.Source; Prefix = @() } }
    }
    throw '未找到支持 sqlite3 的 Python 运行环境。请先运行 install.cmd 或安装 Python 3。'
}

function Invoke-PythonStdin {
    param(
        [Parameter(Mandatory = $true)]$Runtime,
        [Parameter(Mandatory = $true)][string]$Code,
        [string[]]$Arguments = @()
    )
    $allArgs = @($Runtime.Prefix) + @('-') + @($Arguments)
    $output = $Code | & $Runtime.Exe @allArgs
    if ($LASTEXITCODE -ne 0) {
        throw "Python 处理失败（退出码 $LASTEXITCODE）。"
    }
    return ($output -join "`n").Trim()
}

function Resolve-PluginConfigPath {
    $astrbotRoot = Join-Path $repoRoot '.runtime\astrbot'
    if (Test-Path -LiteralPath $EnvFile -PathType Leaf) {
        $cfg = Read-DotEnv -Path $EnvFile
        $astrbotRoot = Get-ConfigValue -Config $cfg -Key 'ASTRBOT_ROOT' -Default $astrbotRoot
    }
    $astrbotRoot = [System.IO.Path]::GetFullPath($astrbotRoot)
    return (Join-Path $astrbotRoot 'data\config\astrbot_plugin_jx3_config.json')
}

Show-PrecheckNotice

if (-not $SkipPrompt) {
    Read-Host '确认已在模拟器中登录推栏小号并开启 Root 后，按回车继续' | Out-Null
}

Write-Step '定位模拟器 ADB 与设备'
$adbExe = Find-AdbExecutable -ExplicitPath $AdbPath
if ([string]::IsNullOrWhiteSpace($adbExe)) {
    throw '未找到 adb.exe。请先启动 MuMu / 雷电等安卓模拟器，或通过 -AdbPath 指定 adb.exe 路径。'
}
Write-Host "使用 ADB：$adbExe"

$deviceSerial = Resolve-AdbDevice -AdbExe $adbExe -PreferredSerial $Serial
Write-Host "已连接设备：$deviceSerial"

Write-Step '检查 Root 权限与推栏应用'
$rootCheck = (& $adbExe -s $deviceSerial shell 'su -c id 2>&1') -join ' '
if ($rootCheck -notmatch 'uid=0\(root\)') {
    throw "当前模拟器未授予 su Root 权限（返回：$rootCheck）。请在模拟器设置中开启 Root 权限并重启模拟器后重试。"
}

$pkgList = @(& $adbExe -s $deviceSerial shell 'pm list packages -3')
$matchedPkg = ''
foreach ($line in $pkgList) {
    if ($line -match '^package:(.+)$') {
        $name = $Matches[1].Trim()
        if ($name -eq $tuilanPackage) {
            $matchedPkg = $name
            break
        }
    }
}
if (-not $matchedPkg) {
    foreach ($line in $pkgList) {
        if ($line -match '^package:(.+)$') {
            $name = $Matches[1].Trim()
            if ($name -match 'jx3companion|tuilan') {
                $matchedPkg = $name
                break
            }
        }
    }
}
if (-not $matchedPkg) {
    throw "模拟器中未检测到《剑网3推栏》应用（$tuilanPackage）。请先在模拟器中安装并登录推栏。"
}
Write-Host "检测到推栏包名：$matchedPkg"

Write-Step '提取推栏 Ticket'
$pythonRuntime = Find-PythonRuntime
$remoteTmp = '/data/local/tmp/jx3-ticket-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
$localTmp = Join-Path ([System.IO.Path]::GetTempPath()) ('jx3-ticket-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$localDb = Join-Path $localTmp 'RKStorage'
$ticket = ''

try {
    New-Item -ItemType Directory -Path $localTmp -Force | Out-Null
    $remoteDb = "/data/data/$matchedPkg/databases/RKStorage"
    $copyCmd = "su -c 'test -f $remoteDb && mkdir -p $remoteTmp && chmod 755 $remoteTmp && cp $remoteDb $remoteTmp/RKStorage && chmod 644 $remoteTmp/RKStorage'"
    & $adbExe -s $deviceSerial shell $copyCmd
    if ($LASTEXITCODE -ne 0) {
        throw "无法读取推栏登录数据库（$remoteDb）。请确认已在推栏 APP 中完成登录并进入过主页。"
    }

    & $adbExe -s $deviceSerial pull "$remoteTmp/RKStorage" $localDb | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $localDb -PathType Leaf)) {
        throw '从模拟器拉取推栏数据库失败。'
    }

    $extractPy = @'
import json
import sqlite3
import sys

db_path = sys.argv[1]
con = sqlite3.connect(db_path)
try:
    row = con.execute(
        "SELECT value FROM catalystLocalStorage WHERE key = 'token'"
    ).fetchone()
    token = (row[0] if row and row[0] else "").strip()
    if not token:
        row2 = con.execute(
            "SELECT value FROM catalystLocalStorage WHERE key = 'ACCOUNT_REDUX_CACHE_V2'"
        ).fetchone()
        if row2 and row2[0]:
            data = json.loads(row2[0])
            if isinstance(data, str):
                data = json.loads(data)
            if isinstance(data, dict):
                token = str(data.get("token") or "").strip()
finally:
    con.close()

if token.startswith('"') and token.endswith('"') and len(token) >= 2:
    token = token[1:-1].strip()
print(token, end="")
'@
    $ticket = Invoke-PythonStdin -Runtime $pythonRuntime -Code $extractPy -Arguments @($localDb)
} finally {
    # 无论成功与否，彻底清理模拟器和本机临时副本，避免凭据残留
    & $adbExe -s $deviceSerial shell "su -c 'rm -rf $remoteTmp'" *> $null
    if (Test-Path -LiteralPath $localTmp) {
        Remove-Item -LiteralPath $localTmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

if ([string]::IsNullOrWhiteSpace($ticket)) {
    throw '未在推栏本地缓存中找到有效登录态。请确认已在模拟器中登录推栏账号并刷新过个人页面。'
}
if ($ticket.Split(':').Count -lt 3 -or $ticket.Length -lt 32) {
    Write-Warning "提取到的内容长度或分段与常见推栏 ticket 格式略有差异（长度 $($ticket.Length)），请以实际测试结果为准。"
}

$masked = if ($ticket.Length -gt 8) {
    $ticket.Substring(0, 4) + '...' + $ticket.Substring($ticket.Length - 4)
} else {
    '***'
}
Write-Host "已成功提取推栏 Ticket（长度 $($ticket.Length)，脱敏：$masked）。" -ForegroundColor Green

if (-not $NoClipboard) {
    $copied = $false
    try {
        Set-Clipboard -Value $ticket
        $copied = $true
    } catch {
        # 部分 Windows 剪贴板占用或非交互会话下 Set-Clipboard 可能失败，改用 clip.exe 写入无换行内容。
        $clipPy = @'
import os
import subprocess

ticket = os.environ.get("JX3_EXTRACTED_TICKET", "")
if not ticket:
    raise SystemExit(1)
subprocess.run(["clip.exe"], input=ticket.encode("utf-8"), check=True)
'@
        $env:JX3_EXTRACTED_TICKET = $ticket
        try {
            Invoke-PythonStdin -Runtime $pythonRuntime -Code $clipPy | Out-Null
            $copied = $true
        } catch {
            Write-Warning "写入剪贴板失败（$($_.Exception.Message)），可改用 -WriteConfig 直接写入配置文件。"
        } finally {
            Remove-Item Env:JX3_EXTRACTED_TICKET -ErrorAction SilentlyContinue
        }
    }
    if ($copied) {
        Write-Host '已复制到 Windows 剪贴板，可在 AstrBot 后台「推栏标识」中直接按 Ctrl+V 粘贴。' -ForegroundColor Green
    }
}

if ($ShowPlaintext) {
    Write-Host ''
    Write-Warning '以下为明文 Ticket，切勿截图或泄露：'
    Write-Host $ticket
}

$pluginConfigPath = Resolve-PluginConfigPath
$shouldWrite = $false
if ($WriteConfig -and $NoWriteConfig) {
    throw '-WriteConfig 与 -NoWriteConfig 不能同时使用。'
} elseif ($WriteConfig) {
    $shouldWrite = $true
} elseif (-not $NoWriteConfig -and (Test-Path -LiteralPath $pluginConfigPath -PathType Leaf)) {
    if (-not $SkipPrompt) {
        $answer = Read-Host "检测到本机插件配置（$pluginConfigPath），是否直接写入 jx3api_ticket？[Y/n]"
        $shouldWrite = ([string]::IsNullOrWhiteSpace($answer) -or $answer.Trim() -match '^(y|yes)$')
    }
}

if ($shouldWrite) {
    if (-not (Test-Path -LiteralPath $pluginConfigPath -PathType Leaf)) {
        throw "找不到插件配置文件：$pluginConfigPath。请先完成安装（install.cmd），或直接将剪贴板内容粘贴到 AstrBot 后台。"
    }
    $writePy = @'
import json
import os
import sys
from pathlib import Path

config_path = Path(sys.argv[1])
ticket = os.environ.get("JX3_EXTRACTED_TICKET", "").strip()
if not ticket:
    raise SystemExit("缺少 ticket")
data = json.loads(config_path.read_text(encoding="utf-8-sig"))
data["jx3api_ticket"] = ticket
config_path.write_text(
    json.dumps(data, ensure_ascii=False, indent=2) + "\n",
    encoding="utf-8-sig",
)
'@
    $env:JX3_EXTRACTED_TICKET = $ticket
    try {
        Invoke-PythonStdin -Runtime $pythonRuntime -Code $writePy -Arguments @($pluginConfigPath) | Out-Null
    } finally {
        Remove-Item Env:JX3_EXTRACTED_TICKET -ErrorAction SilentlyContinue
    }
    Write-Host "已写入插件配置：$pluginConfigPath" -ForegroundColor Green
    Write-Host '请重启或重载 AstrBot 插件使新 Ticket 生效。'
}

Write-Host ''
Write-Host '后续注意事项：' -ForegroundColor Yellow
Write-Host '  1. 现在可以直接关闭模拟器窗口，切勿在推栏 APP 里点击「退出登录」；'
Write-Host '  2. 请勿在手机上再登录同一个小号，否则当前 Ticket 会被顶掉失效；'
Write-Host '  3. 配置生效后可在测试群发送 `在线 <区服> <角色名>` 验证是否可用。'
