[CmdletBinding()]
param(
    [string]$EnvFile,
    [switch]$OpenBrowser
)

if ([string]::IsNullOrWhiteSpace($EnvFile)) {
    $EnvFile = Join-Path $PSScriptRoot '.env'
}

. (Join-Path $PSScriptRoot 'common.ps1')

$config = Read-DotEnv -Path $EnvFile
$repoRoot = Get-RepoRoot
$astrbotRoot = Get-ConfigValue -Config $config -Key 'ASTRBOT_ROOT' -Default (Join-Path $repoRoot '.runtime\astrbot')
$astrbotExe = Get-ConfigValue -Config $config -Key 'ASTRBOT_EXE' -Default (Join-Path $repoRoot '.venv\Scripts\astrbot.exe')
$dashboardPort = [int](Get-ConfigValue -Config $config -Key 'ASTRBOT_DASHBOARD_PORT' -Default '6185')
$onebotPort = [int](Get-ConfigValue -Config $config -Key 'ONEBOT_WS_PORT' -Default '6199')
$onebotUrl = Get-ConfigValue -Config $config -Key 'ONEBOT_WS_URL' -Default "ws://127.0.0.1:${onebotPort}/ws"
$onebotToken = Get-ConfigValue -Config $config -Key 'ONEBOT_WS_TOKEN'
if ($onebotToken -eq '') {
    throw 'ONEBOT_WS_TOKEN must not be empty.'
}

# Auth Token 必填：旧 .env 或手改配置缺这一项时，直接给出明确错误，避免协议插件登录时才失败。
$llAuthToken = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_AUTH_TOKEN' -Default ''
if ($llAuthToken -eq '') {
    throw "LUCKYLILLIA_AUTH_TOKEN 不能为空。请在 $EnvFile 中填写（从 https://auth.luckylillia.com 获取），或重新运行 setup.ps1。"
}

# 1) LuckyLilliaBot 侧配置对齐（OneBot 11 反向 WS + WebUI 端口 + Auth Token）
& (Join-Path $PSScriptRoot 'setup-luckylillia.ps1') -EnvFile $EnvFile

# 2) AstrBot 侧：反向 WS 的端口与令牌跟 .env 对齐，两端不一致会连不上
Sync-AstrBotOneBotConfig -Path (Join-Path $astrbotRoot 'data\cmd_config.json') -Token $onebotToken -Port $onebotPort

# 3) 本机 AstrBot：已在监听就跳过，避免起第二个实例抢端口
$stdoutLog = Join-Path $astrbotRoot 'astrbot-run.out.log'
$stderrLog = Join-Path $astrbotRoot 'astrbot-run.err.log'
if (Test-LocalPort -Port $dashboardPort) {
    Write-Host "AstrBot is already running (port $dashboardPort)."
} else {
    if (-not (Test-Path -LiteralPath $astrbotRoot)) {
        throw "AstrBot root not found: $astrbotRoot. Set ASTRBOT_ROOT in .env."
    }
    if (-not (Test-Path -LiteralPath $astrbotExe)) {
        throw "AstrBot executable not found: $astrbotExe. Set ASTRBOT_EXE in .env."
    }

    # AstrBot 默认拿 CWD 当根目录，显式设 ASTRBOT_ROOT 双保险
    $env:ASTRBOT_ROOT = $astrbotRoot
    # 重定向到文件时 Python 会按系统 ANSI 码页（中文 Windows 是 GBK）写，强制 UTF-8
    $env:PYTHONIOENCODING = 'utf-8'
    $proc = Start-Process -FilePath $astrbotExe `
        -ArgumentList @('run', '-p', "$dashboardPort") `
        -WorkingDirectory $astrbotRoot `
        -WindowStyle Hidden `
        -RedirectStandardOutput $stdoutLog `
        -RedirectStandardError $stderrLog `
        -PassThru
    Set-Content -LiteralPath (Join-Path $PSScriptRoot '.astrbot.pid') -Value $proc.Id
    Write-Host "AstrBot started (PID $($proc.Id)); log: $stdoutLog"
}

# 先等 OneBot 端口起来再拉 LuckyLilliaBot，省掉一次必然失败的重连
$onebotReady = $false
for ($i = 0; $i -lt 60; $i++) {
    if (Test-LocalPort -Port $onebotPort) { $onebotReady = $true; break }
    Start-Sleep -Seconds 1
}
if ($onebotReady) {
    Write-Host "OneBot WS is listening on 127.0.0.1:${onebotPort}."
} else {
    Write-Warning "AstrBot did not open OneBot port ${onebotPort} within 60s; check logs under $astrbotRoot"
}

# 4) 启动 LuckyLilliaBot
$llRoot = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_ROOT' -Default (Join-Path $repoRoot '.runtime\luckylillia')
$llLauncherMode = (Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_LAUNCHER' -Default 'cli').ToLowerInvariant()
$llWebuiHost = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_WEBUI_HOST' -Default '127.0.0.1'
$llWebuiPort = [int](Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_WEBUI_PORT' -Default '3080')
$llInstance = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_INSTANCE' -Default 'default'
$llNtqqMode = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_NTQQ_MODE' -Default 'direct'
$llNtqqProtocol = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_NTQQ_PROTOCOL' -Default 'linux'
$llSignCdn = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_SIGN_CDN' -Default ''
$llQqPath = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_QQ_PATH' -Default ''

$already = @(Get-LuckyLilliaProcesses -Root $llRoot)

if ($already.Count -gt 0) {
    Write-Host 'LuckyLilliaBot is already running.'
} elseif ($llLauncherMode -eq 'desktop') {
    $desktopExe = Resolve-LuckyLilliaLauncher -Root $llRoot -Mode 'desktop'
    if ($desktopExe -eq '') {
        throw "LuckyLillia Desktop launcher not found under: $llRoot"
    }
    Start-Process -FilePath $desktopExe -WorkingDirectory $llRoot
    Write-Host "LuckyLilliaBot Desktop started: $desktopExe"
} else {
    # 官方 CLI 发行包根目录只有 LuckyLillia.cmd，exe 在 bin\ 下且文件名随机。
    $cliExe = Resolve-LuckyLilliaLauncher -Root $llRoot -Mode 'cli'
    if ($cliExe -eq '') {
        throw "LuckyLillia CLI launcher not found under: $llRoot（期望 LuckyLillia.cmd 或 LuckyLillia-CLI.exe）"
    }

    # 绝不传 --ntqq-account 自动登录，避免无人工介入时触发腾讯风控。
    $llArgs = New-Object System.Collections.Generic.List[string]
    $llArgs.Add("--instance=$llInstance")
    $llArgs.Add("--webui-port=$llWebuiPort")
    $llArgs.Add('--plugin')
    $llArgs.Add('@luckylillia-dev/plugin-nt-protocol')
    $llArgs.Add('--plugin')
    $llArgs.Add('@luckylillia-dev/plugin-onebot11')
    $llArgs.Add("--ntqq-mode=$llNtqqMode")
    $llArgs.Add("--ntqq-protocol=$llNtqqProtocol")
    if ($llSignCdn -ne '') {
        $llArgs.Add("--ntqq-sign-cdn=$llSignCdn")
    }
    if ($llNtqqMode -eq 'native' -and $llQqPath -ne '') {
        $llArgs.Add("--ntqq-qq-path=$llQqPath")
    }
    $llArgs.Add("--onebot-ws-reverse-url=$onebotUrl")
    $llArgs.Add("--onebot-ws-reverse-token=$onebotToken")

    # Windows PowerShell 5.1 的 Start-Process 不会自动给含空格的参数加双引号
    $formattedArgs = @($llArgs | ForEach-Object {
        if ($_ -match '[\s"]') {
            '"' + ($_ -replace '"', '\"') + '"'
        } else {
            $_
        }
    })

    $llOutLog = Join-Path $llRoot 'luckylillia-run.out.log'
    $llErrLog = Join-Path $llRoot 'luckylillia-run.err.log'
    $savedAuth = [System.Environment]::GetEnvironmentVariable('AUTH_TOKEN', 'Process')
    try {
        if ($llAuthToken -ne '') {
            [System.Environment]::SetEnvironmentVariable('AUTH_TOKEN', $llAuthToken, 'Process')
        }
        $llProc = Start-Process -FilePath $cliExe `
            -ArgumentList $formattedArgs `
            -WorkingDirectory $llRoot `
            -WindowStyle Hidden `
            -RedirectStandardOutput $llOutLog `
            -RedirectStandardError $llErrLog `
            -PassThru
        Set-Content -LiteralPath (Join-Path $PSScriptRoot '.luckylillia.pid') -Value $llProc.Id
        Write-Host "LuckyLilliaBot CLI started (PID $($llProc.Id)); log: $llOutLog"
    } finally {
        [System.Environment]::SetEnvironmentVariable('AUTH_TOKEN', $savedAuth, 'Process')
    }
}

$llReady = $false
if ($llLauncherMode -ne 'desktop') {
    for ($i = 0; $i -lt 45; $i++) {
        if (Test-LocalPort -Port $llWebuiPort) { $llReady = $true; break }
        Start-Sleep -Seconds 1
    }
}

Write-Host ''
Write-Host "AstrBot WebUI:      http://127.0.0.1:${dashboardPort}"
Write-Host "LuckyLillia WebUI:  http://${llWebuiHost}:${llWebuiPort}"
if ($llLauncherMode -ne 'desktop' -and -not $llReady) {
    Write-Warning "LuckyLillia WebUI 尚未在 45s 内就绪（首次运行正在下载 Node.js 与 NTQQ/OneBot11 插件，属正常现象），请查看日志：$llRoot\luckylillia-run.out.log"
}
if ($OpenBrowser -and $llLauncherMode -ne 'desktop') {
    try {
        Start-Process "http://${llWebuiHost}:${llWebuiPort}"
    } catch {
        Write-Warning "Could not open browser automatically: $($_.Exception.Message)"
    }
}
