[CmdletBinding()]
param(
    [string]$EnvFile
)

if ([string]::IsNullOrWhiteSpace($EnvFile)) {
    $EnvFile = Join-Path $PSScriptRoot '.env'
}

. (Join-Path $PSScriptRoot 'common.ps1')

$config = Read-DotEnv -Path $EnvFile
$configDir = Resolve-NapCatConfigDir -Config $config
$webuiToken = Get-ConfigValue -Config $config -Key 'NAPCAT_WEBUI_TOKEN'
$onebotToken = Get-ConfigValue -Config $config -Key 'ONEBOT_WS_TOKEN'
if ($webuiToken -eq '' -or $onebotToken -eq '') {
    throw 'NAPCAT_WEBUI_TOKEN / ONEBOT_WS_TOKEN must not be empty.'
}

$webui = [ordered]@{
    host             = Get-ConfigValue -Config $config -Key 'NAPCAT_WEBUI_HOST' -Default '127.0.0.1'
    port             = [int](Get-ConfigValue -Config $config -Key 'NAPCAT_WEBUI_PORT' -Default '6099')
    token            = $webuiToken
    loginRate        = 3
    autoLoginAccount = ''
}

$onebot = [ordered]@{
    network = [ordered]@{
        httpServers      = @()
        httpSseServers   = @()
        httpClients      = @()
        websocketServers = @()
        websocketClients = @(
            [ordered]@{
                enable            = $true
                name              = 'astrbot'
                url               = Get-ConfigValue -Config $config -Key 'ONEBOT_WS_URL' -Default 'ws://127.0.0.1:6199/ws'
                reportSelfMessage = $false
                messagePostFormat = 'array'
                token             = $onebotToken
                debug             = $false
                heartInterval     = 30000
                reconnectInterval = 30000
            }
        )
        plugins          = @()
    }
    musicSignUrl        = ''
    enableLocalFile2Url = $false
    parseMultMsg        = $false
}

Write-JsonFile -Path (Join-Path $configDir 'webui.json') -Value $webui
Write-JsonFile -Path (Join-Path $configDir 'onebot11.json') -Value $onebot

# 默认启用 Windows 无头 Shell 对应的 Napi2Native 反检测开关与自动对时，
# 降低运行 2-3 小时后触发 QQNT O3 环境风控踢线的概率；设为 0 可交由 WebUI 自行管理。
$antiDetect = Get-ConfigValue -Config $config -Key 'NAPCAT_ANTI_DETECT' -Default '1'
if ($antiDetect -notin @('0', 'false', 'False', 'FALSE')) {
    $napcatFileSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    [void]$napcatFileSet.Add((Join-Path $configDir 'napcat.json'))

    $qqAccount = Get-ConfigValue -Config $config -Key 'NAPCAT_QQ_ACCOUNT'
    if ($qqAccount -ne '') {
        $accountNapcatFile = Join-Path $configDir ("napcat_${qqAccount}.json")
        if (Test-Path -LiteralPath $accountNapcatFile) {
            [void]$napcatFileSet.Add($accountNapcatFile)
        }
    }
    foreach ($existingAccountFile in @(Get-ChildItem -LiteralPath $configDir -Filter 'napcat_*.json' -File -ErrorAction SilentlyContinue)) {
        if ($existingAccountFile.Name -match '^napcat_\d+\.json$') {
            [void]$napcatFileSet.Add($existingAccountFile.FullName)
        }
    }

    $baseNapcatFile = Join-Path $configDir 'napcat.json'
    foreach ($napcatFile in $napcatFileSet) {
        $isBaseFile = [string]::Equals($napcatFile, $baseNapcatFile, [System.StringComparison]::OrdinalIgnoreCase)
        $current = [ordered]@{
            fileLog         = (-not $isBaseFile)
            consoleLog      = $true
            fileLogLevel    = 'debug'
            consoleLogLevel = 'info'
            packetBackend   = 'auto'
            packetServer    = ''
            o3HookMode      = 1
            autoTimeSync    = $true
            bypass          = [ordered]@{
                hook      = $true
                window    = $true
                module    = $true
                process   = $true
                container = $false
                js        = $true
            }
        }
        if (Test-Path -LiteralPath $napcatFile) {
            try {
                $parsed = Get-Content -LiteralPath $napcatFile -Raw -Encoding UTF8 | ConvertFrom-Json
                foreach ($prop in $parsed.PSObject.Properties) {
                    $current[$prop.Name] = $prop.Value
                }
            } catch {
                Write-Warning "Failed to parse existing $napcatFile, rewriting with safe defaults."
            }
        }
        $current['o3HookMode'] = 1
        $current['autoTimeSync'] = $true
        $current['bypass'] = [ordered]@{
            hook      = $true
            window    = $true
            module    = $true
            process   = $true
            container = $false
            js        = $true
        }
        Write-JsonFile -Path $napcatFile -Value $current
    }
}

Write-Host "NapCat config written: $configDir"
$webuiHost = Get-ConfigValue -Config $config -Key 'NAPCAT_WEBUI_HOST' -Default '127.0.0.1'
$webuiPort = Get-ConfigValue -Config $config -Key 'NAPCAT_WEBUI_PORT' -Default '6099'
Write-Host "WebUI: http://${webuiHost}:${webuiPort}"
