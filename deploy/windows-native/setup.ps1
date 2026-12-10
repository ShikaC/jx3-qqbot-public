[CmdletBinding()]
param(
    [string]$EnvFile,
    [string]$Jx3Token,
    [string]$Jx3TokenLv1,
    [string]$LlmApiKey,
    [string]$LlmBaseUrl = 'https://api.deepseek.com/v1',
    [string]$LlmModel = 'deepseek-flash',
    [string]$LlmProvider = 'deepseek',
    [string]$LuckyLilliaRoot,
    [string]$PipIndexUrl = 'https://pypi.tuna.tsinghua.edu.cn/simple',
    [int]$DashboardPort = 6185,
    [int]$OneBotPort = 6199,
    [int]$LuckyLilliaPort = 3080,
    [switch]$Reconfigure,
    [switch]$NoStart,
    [switch]$CheckOnly,
    [switch]$NoOpenBrowser,
    [switch]$SkipLuckyLilliaDownload
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Python 子进程输出统一按 UTF-8 处理，避免中文在 Windows PowerShell 5.1 下乱码
$env:PYTHONIOENCODING = 'utf-8'
try {
    [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
} catch {
    # 输出被重定向时设置可能失败，忽略即可
}

# Windows PowerShell 5.1 默认可能只用 TLS 1.0，下载 GitHub / PyPI 会失败。
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch {
    # 旧系统不支持时忽略，后续下载失败会给出提示
}

if ([string]::IsNullOrWhiteSpace($EnvFile)) {
    $EnvFile = Join-Path $PSScriptRoot '.env'
}
$EnvFile = [System.IO.Path]::GetFullPath($EnvFile)

. (Join-Path $PSScriptRoot 'common.ps1')

$repoRoot = Get-RepoRoot
$runtimeRoot = Join-Path $repoRoot '.runtime'
$downloadRoot = Join-Path $runtimeRoot 'downloads'
$venvRoot = Join-Path $repoRoot '.venv'
$venvPython = Join-Path $venvRoot 'Scripts\python.exe'
$venvAstrbot = Join-Path $venvRoot 'Scripts\astrbot.exe'
$astrbotRootDefault = Join-Path $runtimeRoot 'astrbot'
$requirementsFile = Join-Path $PSScriptRoot 'requirements.txt'
$configureScript = Join-Path $PSScriptRoot 'configure_instance.py'
$personaFile = Join-Path $repoRoot 'deploy\config\default-persona.txt'

function Write-Step {
    param([Parameter(Mandatory = $true)][string]$Text)
    Write-Host ''
    Write-Host "== $Text ==" -ForegroundColor Cyan
}

function Read-SecretText {
    # 用掩码读取密钥，避免 Token / API Key 直接显示在屏幕上。
    param([Parameter(Mandatory = $true)][string]$Prompt)
    $secure = Read-Host $Prompt -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try {
        return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
    } finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    }
}

function New-RandomHex {
    param([int]$Bytes = 16)
    $buffer = New-Object byte[] $Bytes
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($buffer) } finally { $rng.Dispose() }
    return -join ($buffer | ForEach-Object { $_.ToString('x2') })
}

function New-DashboardPassword {
    $upper = 'ABCDEFGHJKLMNPQRSTUVWXYZ'
    $lower = 'abcdefghijkmnopqrstuvwxyz'
    $digits = '23456789'
    $all = $upper + $lower + $digits
    $chars = New-Object System.Collections.Generic.List[string]
    $chars.Add([string]$upper[(Get-Random -Maximum $upper.Length)])
    $chars.Add([string]$lower[(Get-Random -Maximum $lower.Length)])
    $chars.Add([string]$digits[(Get-Random -Maximum $digits.Length)])
    for ($i = 0; $i -lt 17; $i++) {
        $chars.Add([string]$all[(Get-Random -Maximum $all.Length)])
    }
    return -join ($chars | Sort-Object { Get-Random })
}

function Test-PortInUse {
    param([Parameter(Mandatory = $true)][int]$Port)
    return [bool](Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue)
}

function Get-FreePort {
    param(
        [Parameter(Mandatory = $true)][int]$Preferred,
        [int]$Span = 100
    )
    for ($port = $Preferred; $port -lt ($Preferred + $Span); $port++) {
        if (-not (Test-PortInUse -Port $port)) { return $port }
    }
    throw "从 $Preferred 开始连续 $Span 个端口都被占用，请手动指定端口。"
}

function Invoke-Download {
    param(
        [Parameter(Mandatory = $true)][string[]]$Urls,
        [Parameter(Mandatory = $true)][string]$OutFile,
        [string]$Sha256
    )
    New-Item -ItemType Directory -Path (Split-Path -Parent $OutFile) -Force | Out-Null
    foreach ($url in $Urls) {
        try {
            Write-Host "下载：$url"
            Invoke-WebRequest -Uri $url -OutFile $OutFile -UseBasicParsing -TimeoutSec 180
            if ((Get-Item -LiteralPath $OutFile).Length -le 0) {
                Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue
                throw '下载内容为空。'
            }
            if ($Sha256) {
                $actual = (Get-FileHash -LiteralPath $OutFile -Algorithm SHA256).Hash
                if ($actual -ne $Sha256) {
                    Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue
                    Write-Warning "SHA256 校验失败：$url（期望 $Sha256，实际 $actual）"
                    continue
                }
                Write-Host "SHA256 校验通过：$actual"
            }
            return
        } catch {
            Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue
            Write-Warning "下载失败：$($_.Exception.Message)"
        }
    }
    throw "所有下载地址都失败或未通过校验：$OutFile"
}

function Get-PythonLauncher {
    $candidates = New-Object System.Collections.Generic.List[object]
    $py = Get-Command py.exe -ErrorAction SilentlyContinue
    if ($py) {
        $candidates.Add([pscustomobject]@{ Exe = $py.Source; Prefix = @('-3.12') })
        $candidates.Add([pscustomobject]@{ Exe = $py.Source; Prefix = @('-3') })
    }
    foreach ($name in @('python.exe', 'python3.exe')) {
        $cmd = Get-Command $name -ErrorAction SilentlyContinue
        if ($cmd) {
            $candidates.Add([pscustomobject]@{ Exe = $cmd.Source; Prefix = @() })
        }
    }

    foreach ($candidate in $candidates) {
        $checkArgs = @($candidate.Prefix) + @(
            '-c',
            'import sys; raise SystemExit(0 if sys.version_info >= (3, 10) else 1)'
        )
        $previous = $ErrorActionPreference
        $ErrorActionPreference = 'SilentlyContinue'
        try {
            & $candidate.Exe @checkArgs *> $null
            $code = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $previous
        }
        if ($code -eq 0) { return $candidate }
    }
    return $null
}

function Install-PythonRuntime {
    Write-Host '未找到 Python 3.10+，尝试自动安装 Python 3.12...'
    $winget = Get-Command winget.exe -ErrorAction SilentlyContinue
    if ($winget) {
        try {
            & $winget.Source install -e --id Python.Python.3.12 --scope user --silent `
                --accept-package-agreements --accept-source-agreements --disable-interactivity
        } catch {
            Write-Warning "winget 安装失败：$($_.Exception.Message)"
        }
    }

    $known = @(
        (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python312\python.exe'),
        (Join-Path $env:ProgramFiles 'Python312\python.exe')
    )
    foreach ($path in $known) {
        if (Test-Path -LiteralPath $path) {
            return [pscustomobject]@{ Exe = $path; Prefix = @() }
        }
    }

    $installer = Join-Path $downloadRoot 'python-3.12.10-amd64.exe'
    Invoke-Download -Urls @('https://www.python.org/ftp/python/3.12.10/python-3.12.10-amd64.exe') -OutFile $installer
    $signature = Get-AuthenticodeSignature -FilePath $installer
    if ($signature.Status -ne 'Valid') {
        throw "Python 安装器数字签名校验失败（$($signature.Status)）。已保留文件：$installer"
    }
    $proc = Start-Process -FilePath $installer -Wait -PassThru -WindowStyle Hidden -ArgumentList @(
        '/quiet',
        'InstallAllUsers=0',
        'PrependPath=1',
        'Include_launcher=1',
        'Include_test=0'
    )
    if ($proc.ExitCode -ne 0) {
        throw "Python 安装器退出码：$($proc.ExitCode)。请手动安装 Python 3.12 后重试。"
    }
    foreach ($path in $known) {
        if (Test-Path -LiteralPath $path) {
            return [pscustomobject]@{ Exe = $path; Prefix = @() }
        }
    }
    throw 'Python 安装后仍找不到 python.exe，请手动安装 Python 3.12 后重试。'
}

function Ensure-Venv {
    param([Parameter(Mandatory = $true)]$Launcher)
    if (Test-Path -LiteralPath $venvPython) { return }
    Write-Step '创建 Python 虚拟环境'
    $venvArgs = @($Launcher.Prefix) + @('-m', 'venv', $venvRoot)
    & $Launcher.Exe @venvArgs
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $venvPython)) {
        throw '创建 Python 虚拟环境失败。'
    }
}

function Install-Requirements {
    Write-Step '安装 AstrBot 与插件依赖（首次约 1~2 GB，请耐心等待）'
    & $venvPython -m pip install --upgrade pip
    if ($LASTEXITCODE -ne 0) { throw '升级 pip 失败。' }

    $pipArgs = @('-m', 'pip', 'install', '-r', $requirementsFile)
    if ($PipIndexUrl) { $pipArgs += @('-i', $PipIndexUrl) }
    & $venvPython @pipArgs
    if ($LASTEXITCODE -ne 0 -and $PipIndexUrl) {
        Write-Warning '镜像安装失败，改用官方 PyPI 重试。'
        & $venvPython -m pip install -r $requirementsFile
    }
    if ($LASTEXITCODE -ne 0) { throw '依赖安装失败。' }
}

function Ensure-AstrBotInstance {
    param(
        [Parameter(Mandatory = $true)][string]$Password,
        [Parameter(Mandatory = $true)][bool]$ForcePassword
    )
    if (-not (Test-Path -LiteralPath $astrbotRoot)) {
        New-Item -ItemType Directory -Path $astrbotRoot -Force | Out-Null
    }
    if (-not (Test-Path -LiteralPath (Join-Path $astrbotRoot '.astrbot'))) {
        Write-Step '初始化 AstrBot 实例'
        Push-Location $astrbotRoot
        try {
            $env:ASTRBOT_DASHBOARD_INITIAL_PASSWORD = $Password
            & $venvAstrbot init -y
            if ($LASTEXITCODE -ne 0) { throw 'AstrBot 初始化失败。' }
        } finally {
            Remove-Item Env:ASTRBOT_DASHBOARD_INITIAL_PASSWORD -ErrorAction SilentlyContinue
            Pop-Location
        }
    } else {
        Write-Host "AstrBot 实例已存在：$astrbotRoot"
        if ($ForcePassword) {
            Push-Location $astrbotRoot
            try {
                & $venvAstrbot conf set dashboard.password $Password
                if ($LASTEXITCODE -ne 0) { throw '设置 Dashboard 密码失败。' }
            } finally {
                Pop-Location
            }
        }
    }
}

function Resolve-LuckyLilliaRoot {
    param(
        [string]$ParamRoot,
        [string]$ConfiguredRoot
    )
    $defaultRoot = Join-Path $runtimeRoot 'luckylillia'
    foreach ($candidate in @($ParamRoot, $ConfiguredRoot, $defaultRoot)) {
        if ([string]::IsNullOrWhiteSpace($candidate) -or -not (Test-Path -LiteralPath $candidate)) {
            continue
        }
        # 官方 CLI 包只有 LuckyLillia.cmd（exe 在 bin\ 下且文件名随机），不能只认 .exe。
        if ((Resolve-LuckyLilliaLauncher -Root $candidate -Mode 'cli') -ne '') {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }
    return ''
}

function Install-LuckyLillia {
    Write-Step '下载并安装 LuckyLilliaBot（CLI）'
    $targetRoot = Join-Path $runtimeRoot 'luckylillia'
    New-Item -ItemType Directory -Path $targetRoot -Force | Out-Null

    # 固定版本并校验 SHA-256；digest 来自 LuckyLilliaBot 官方 GitHub Release 资产元数据。
    $llVersion = 'v9.0.13'
    $llSha256 = '6c4a9891ff62583ab1793bdb26ccda16218834b711617c6de24fbf3deb633b6b'
    $cliZip = Join-Path $downloadRoot "LuckyLillia-CLI-win-x64-$llVersion.zip"
    $officialUrl = "https://github.com/LuckyLilliaDev/LuckyLilliaBot/releases/download/$llVersion/LuckyLillia-CLI-win-x64.zip"
    Invoke-Download -Urls @(
        $officialUrl,
        "https://ghfast.top/$officialUrl"
    ) -OutFile $cliZip -Sha256 $llSha256
    Expand-Archive -LiteralPath $cliZip -DestinationPath $targetRoot -Force

    $resolved = Resolve-LuckyLilliaRoot -ParamRoot $targetRoot -ConfiguredRoot ''
    if (-not $resolved) {
        throw "解压后未在 $targetRoot 中找到 LuckyLillia.cmd / LuckyLillia.exe / LuckyLillia-CLI.exe。"
    }
    return $resolved
}

function Write-SetupEnv {
    param(
        [Parameter(Mandatory = $true)][string]$LuckyLilliaRootPath,
        [Parameter(Mandatory = $true)][string]$LauncherMode,
        [Parameter(Mandatory = $true)][string]$WebUiHost,
        [Parameter(Mandatory = $true)][int]$WebUiPort,
        [Parameter(Mandatory = $true)][string]$InstanceName,
        [Parameter(Mandatory = $true)][string]$NtqqMode,
        [Parameter(Mandatory = $true)][string]$NtqqProtocol,
        [string]$SignCdnValue = '',
        [string]$QqPathValue = '',
        [string]$AuthTokenValue = '',
        [Parameter(Mandatory = $true)][string]$OneBotToken,
        [Parameter(Mandatory = $true)][int]$OneBotPort,
        [Parameter(Mandatory = $true)][string]$AstrBotRootPath,
        [Parameter(Mandatory = $true)][int]$DashboardPortValue,
        [Parameter(Mandatory = $true)][string]$DashboardUser,
        [Parameter(Mandatory = $true)][string]$DashboardPasswordValue
    )
    New-Item -ItemType Directory -Path (Split-Path -Parent $EnvFile) -Force | Out-Null
    $lines = @(
        '# 由 setup.ps1 生成；包含本机凭据，不要提交到 Git。',
        '',
        '# --- LuckyLilliaBot ---',
        "LUCKYLILLIA_ROOT=$LuckyLilliaRootPath",
        "LUCKYLILLIA_LAUNCHER=$LauncherMode",
        "LUCKYLILLIA_WEBUI_HOST=$WebUiHost",
        "LUCKYLILLIA_WEBUI_PORT=$WebUiPort",
        "LUCKYLILLIA_INSTANCE=$InstanceName",
        "LUCKYLILLIA_NTQQ_MODE=$NtqqMode",
        "LUCKYLILLIA_NTQQ_PROTOCOL=$NtqqProtocol",
        "LUCKYLILLIA_SIGN_CDN=$SignCdnValue",
        "LUCKYLILLIA_QQ_PATH=$QqPathValue",
        "LUCKYLILLIA_AUTH_TOKEN=$AuthTokenValue",
        '',
        '# --- OneBot v11 ---',
        "ONEBOT_WS_URL=ws://127.0.0.1:$OneBotPort/ws",
        "ONEBOT_WS_TOKEN=$OneBotToken",
        "ONEBOT_WS_PORT=$OneBotPort",
        '',
        '# --- AstrBot ---',
        "ASTRBOT_ROOT=$AstrBotRootPath",
        "ASTRBOT_EXE=$venvAstrbot",
        "ASTRBOT_DASHBOARD_PORT=$DashboardPortValue",
        "ASTRBOT_DASHBOARD_USERNAME=$DashboardUser",
        "ASTRBOT_DASHBOARD_PASSWORD=$DashboardPasswordValue"
    )
    [System.IO.File]::WriteAllLines($EnvFile, $lines, (New-Object System.Text.UTF8Encoding($false)))
}

function Invoke-ConfigureInstance {
    param([switch]$PersonaOnly)
    $cliArgs = @(
        $configureScript,
        '--root', $astrbotRoot,
        '--onebot-token', $onebotToken,
        '--onebot-port', "$onebotPort",
        '--dashboard-port', "$dashboardPort",
        '--dashboard-username', $dashboardUsername,
        '--llm-base-url', $LlmBaseUrl,
        '--llm-model', $LlmModel,
        '--llm-provider', $LlmProvider
    )
    if (Test-Path -LiteralPath $personaFile) {
        $cliArgs += @('--persona-file', $personaFile)
    }
    if ($PersonaOnly) { $cliArgs += '--persona-only' }

    $env:JX3_SETUP_JX3_TOKEN = $Jx3Token
    $env:JX3_SETUP_JX3_TOKEN_LV1 = $Jx3TokenLv1
    $env:JX3_SETUP_LLM_KEY = $LlmApiKey
    try {
        & $venvPython @cliArgs
        if ($LASTEXITCODE -ne 0) { throw '写入 AstrBot / 插件配置失败。' }
    } finally {
        Remove-Item Env:JX3_SETUP_JX3_TOKEN -ErrorAction SilentlyContinue
        Remove-Item Env:JX3_SETUP_JX3_TOKEN_LV1 -ErrorAction SilentlyContinue
        Remove-Item Env:JX3_SETUP_LLM_KEY -ErrorAction SilentlyContinue
    }
}

# --- 读取已有配置 ---
$config = @{}
if (Test-Path -LiteralPath $EnvFile) {
    $config = Read-DotEnv -Path $EnvFile
}

$astrbotRoot = Get-ConfigValue -Config $config -Key 'ASTRBOT_ROOT' -Default $astrbotRootDefault
$astrbotRoot = [System.IO.Path]::GetFullPath($astrbotRoot)
$llConfigured = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_ROOT'
$llLauncher = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_LAUNCHER' -Default 'cli'
$llWebuiHost = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_WEBUI_HOST' -Default '127.0.0.1'
$llInstance = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_INSTANCE' -Default 'default'
$llNtqqMode = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_NTQQ_MODE' -Default 'direct'
$llNtqqProtocol = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_NTQQ_PROTOCOL' -Default 'linux'
$llSignCdn = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_SIGN_CDN'
$llQqPath = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_QQ_PATH'
$llAuthToken = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_AUTH_TOKEN'
$onebotToken = Get-ConfigValue -Config $config -Key 'ONEBOT_WS_TOKEN'
$dashboardUsername = Get-ConfigValue -Config $config -Key 'ASTRBOT_DASHBOARD_USERNAME' -Default 'astrbot'
$dashboardPassword = Get-ConfigValue -Config $config -Key 'ASTRBOT_DASHBOARD_PASSWORD'
$hadDashboardPassword = -not [string]::IsNullOrWhiteSpace($dashboardPassword)

if ($Reconfigure -or [string]::IsNullOrWhiteSpace($onebotToken)) { $onebotToken = New-RandomHex -Bytes 16 }
if ($Reconfigure -or [string]::IsNullOrWhiteSpace($dashboardPassword)) { $dashboardPassword = New-DashboardPassword }

$configuredDashboardPort = Get-ConfigValue -Config $config -Key 'ASTRBOT_DASHBOARD_PORT'
if ($configuredDashboardPort) {
    $dashboardPort = [int]$configuredDashboardPort
} else {
    $dashboardPort = Get-FreePort -Preferred $DashboardPort
}
$configuredOneBotPort = Get-ConfigValue -Config $config -Key 'ONEBOT_WS_PORT'
if ($configuredOneBotPort) {
    $onebotPort = [int]$configuredOneBotPort
} else {
    $onebotPort = Get-FreePort -Preferred $OneBotPort
}
$configuredLlWebuiPort = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_WEBUI_PORT'
if ($configuredLlWebuiPort) {
    $llWebuiPort = [int]$configuredLlWebuiPort
} else {
    $llWebuiPort = Get-FreePort -Preferred $LuckyLilliaPort
}

# --- 只做环境检查（不写任何文件、不启动服务） ---
if ($CheckOnly) {
    $launcher = Get-PythonLauncher
    Write-Step '环境检查结果'
    Write-Host "项目目录：$repoRoot"
    Write-Host "AstrBot 实例：$astrbotRoot"
    Write-Host "LuckyLilliaBot 目录：$(if ($llConfigured) { $llConfigured } else { '未配置' })"
    Write-Host "系统 Python：$(if ($launcher) { $launcher.Exe } else { '未找到 3.10+（安装时会自动下载）' })"
    Write-Host "Python 虚拟环境：$(if (Test-Path -LiteralPath $venvPython) { '已存在' } else { '未创建' })"
    Write-Host "Dashboard 端口：$dashboardPort"
    Write-Host "OneBot 端口：$onebotPort"
    Write-Host "LuckyLillia WebUI 端口：$llWebuiPort"
    return
}

# --- 复用或询问两个 Key ---
$existingJx3Token = ''
$existingJx3TokenLv1 = ''
$pluginConfigPath = Join-Path $astrbotRoot 'data\config\astrbot_plugin_jx3_config.json'
if (Test-Path -LiteralPath $pluginConfigPath) {
    try {
        $pluginJson = Get-Content -LiteralPath $pluginConfigPath -Raw -Encoding utf8 | ConvertFrom-Json
        if ($pluginJson.PSObject.Properties['jx3api_token_lv2'] -and $pluginJson.jx3api_token_lv2) {
            $existingJx3Token = [string]$pluginJson.jx3api_token_lv2
        } elseif ($pluginJson.PSObject.Properties['jx3api_token'] -and $pluginJson.jx3api_token) {
            $existingJx3Token = [string]$pluginJson.jx3api_token
        }
        if ($pluginJson.PSObject.Properties['jx3api_token_lv1'] -and $pluginJson.jx3api_token_lv1) {
            $existingJx3TokenLv1 = [string]$pluginJson.jx3api_token_lv1
        }
    } catch {
        $existingJx3Token = ''
        $existingJx3TokenLv1 = ''
    }
}

$existingLlmKey = ''
$cmdConfigPath = Join-Path $astrbotRoot 'data\cmd_config.json'
if (Test-Path -LiteralPath $cmdConfigPath) {
    try {
        $cmdJson = Get-Content -LiteralPath $cmdConfigPath -Raw -Encoding utf8 | ConvertFrom-Json
        $source = @($cmdJson.provider_sources) | Where-Object { $_.id -eq 'deepseek' } | Select-Object -First 1
        if ($source -and $source.key) { $existingLlmKey = [string]$source.key[0] }
    } catch {
        $existingLlmKey = ''
    }
}

if ([string]::IsNullOrWhiteSpace($Jx3Token)) {
    if ($existingJx3Token -and -not $Reconfigure) {
        $Jx3Token = $existingJx3Token
        Write-Host '检测到已有 JX3API Token，本次直接复用。'
    } else {
        $Jx3Token = Read-SecretText -Prompt '请粘贴 JX3API Token（建议 LV2 令牌，可调用全部查询；输入不显示）'
    }
}
if ([string]::IsNullOrWhiteSpace($Jx3TokenLv1) -and $existingJx3TokenLv1 -and -not $Reconfigure) {
    $Jx3TokenLv1 = $existingJx3TokenLv1
}
if ([string]::IsNullOrWhiteSpace($Jx3Token) -and [string]::IsNullOrWhiteSpace($Jx3TokenLv1)) {
    throw 'JX3API Token 不能为空。'
}

if ([string]::IsNullOrWhiteSpace($LlmApiKey)) {
    if ($existingLlmKey -and -not $Reconfigure) {
        $LlmApiKey = $existingLlmKey
        Write-Host '检测到已有 LLM API Key，本次直接复用。'
    } else {
        $LlmApiKey = Read-SecretText -Prompt '请粘贴 LLM API Key 后回车（默认 DeepSeek；直接回车表示只启用剑三查询）'
    }
}

# LuckyLillia Auth Token 必填：没有它 NTQQ 协议插件无法登录 QQ。
if ([string]::IsNullOrWhiteSpace($llAuthToken)) {
    $llAuthToken = Read-SecretText -Prompt '请粘贴 LuckyLillia Auth Token（https://auth.luckylillia.com 获取；输入不显示）'
}
if ([string]::IsNullOrWhiteSpace($llAuthToken)) {
    throw 'LuckyLillia Auth Token 不能为空。请到 https://auth.luckylillia.com 获取后重试。'
}

# --- Python / AstrBot ---
if (-not (Test-Path -LiteralPath $venvPython)) {
    $launcher = Get-PythonLauncher
    if (-not $launcher) { $launcher = Install-PythonRuntime }
    Ensure-Venv -Launcher $launcher
}

$astrbotVersion = ''
$previous = $ErrorActionPreference
$ErrorActionPreference = 'SilentlyContinue'
try {
    $astrbotVersion = (& $venvPython -c "import importlib.metadata as m; print(m.version('astrbot'))" 2>$null)
} finally {
    $ErrorActionPreference = $previous
}
if ($LASTEXITCODE -ne 0 -or -not $astrbotVersion -or $astrbotVersion.Trim() -ne '4.29.4') {
    Install-Requirements
}

Write-Step '准备 AstrBot 实例'
Ensure-AstrBotInstance -Password $dashboardPassword -ForcePassword:($Reconfigure -or -not $hadDashboardPassword)

# --- LuckyLilliaBot ---
$resolvedLlRoot = Resolve-LuckyLilliaRoot -ParamRoot $LuckyLilliaRoot -ConfiguredRoot $llConfigured
if (-not $resolvedLlRoot) {
    if ($SkipLuckyLilliaDownload) {
        throw '没有找到可用的 LuckyLilliaBot。请手动安装后，用 -LuckyLilliaRoot 指定目录。'
    }
    $resolvedLlRoot = Install-LuckyLillia
}

# --- 写配置、同步插件 ---
Write-Step '写入本机部署配置'
Write-SetupEnv `
    -LuckyLilliaRootPath $resolvedLlRoot `
    -LauncherMode $llLauncher `
    -WebUiHost $llWebuiHost `
    -WebUiPort $llWebuiPort `
    -InstanceName $llInstance `
    -NtqqMode $llNtqqMode `
    -NtqqProtocol $llNtqqProtocol `
    -SignCdnValue $llSignCdn `
    -QqPathValue $llQqPath `
    -AuthTokenValue $llAuthToken `
    -OneBotToken $onebotToken `
    -OneBotPort $onebotPort `
    -AstrBotRootPath $astrbotRoot `
    -DashboardPortValue $dashboardPort `
    -DashboardUser $dashboardUsername `
    -DashboardPasswordValue $dashboardPassword
Write-Host "配置已写入：$EnvFile"

Write-Step '安装剑三插件'
& (Join-Path $PSScriptRoot 'install-plugin.ps1') -EnvFile $EnvFile -NoReload

Write-Step '写入 AstrBot、LLM 与 JX3 Token 配置'
Invoke-ConfigureInstance

if ($NoStart) {
    Write-Host ''
    Write-Host '安装已完成（按 -NoStart 未启动）。'
    Write-Host "启动命令：powershell -ExecutionPolicy Bypass -File `"$PSScriptRoot\start.ps1`" -EnvFile `"$EnvFile`""
    return
}

Write-Step '启动 AstrBot 与 LuckyLilliaBot'
& (Join-Path $PSScriptRoot 'start.ps1') -EnvFile $EnvFile -OpenBrowser:(!$NoOpenBrowser)

$dashboardReady = $false
for ($i = 0; $i -lt 60; $i++) {
    if (Test-LocalPort -Port $dashboardPort) { $dashboardReady = $true; break }
    Start-Sleep -Seconds 2
}
if (-not $dashboardReady) {
    $errLog = Join-Path $astrbotRoot 'astrbot-run.err.log'
    throw "AstrBot 没有在端口 $dashboardPort 上启动。请查看日志：$errLog"
}

# AstrBot 首次启动后才创建 data_v4.db，此时再写入默认人格。
$dbPath = Join-Path $astrbotRoot 'data\data_v4.db'
for ($i = 0; $i -lt 60; $i++) {
    if (Test-Path -LiteralPath $dbPath) { break }
    Start-Sleep -Seconds 2
}
if (Test-Path -LiteralPath $dbPath) {
    Write-Step '写入默认群友人格'
    Invoke-ConfigureInstance -PersonaOnly
}

Write-Host ''
Write-Host '========================================' -ForegroundColor Green
Write-Host ' 安装完成，接下来只需要做两件事：' -ForegroundColor Green
Write-Host '========================================' -ForegroundColor Green
Write-Host '1. 在 LuckyLilliaBot WebUI 填入 Auth Token（从 https://auth.luckylillia.com 获取）并用 QQ 小号扫码登录：'
Write-Host "   http://${llWebuiHost}:${llWebuiPort}"
Write-Host '2. 在 QQ 群里发送：绑定区服 梦江南'
Write-Host ''
Write-Host "AstrBot 管理后台：http://127.0.0.1:$dashboardPort"
Write-Host "后台账号：$dashboardUsername"
Write-Host "后台密码：$dashboardPassword"
Write-Host ''
Write-Host '剑三查询：在群里发 `功能` 查看菜单。'
Write-Host 'AI 聊天：是否回话由 AstrBot 自身的模型和唤醒规则决定。'
Write-Host '剑三插件固定到上游已验证版本；后台「更新插件」升级后如需恢复固定版本，请重新运行安装脚本。'
Write-Host ''
Write-Host "本机凭据保存在：$EnvFile（不要上传、不要截图分享）"
Write-Host '以后启动机器人：双击项目根目录的 start.cmd。'
