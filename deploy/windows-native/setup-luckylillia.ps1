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
if (-not (Test-Path -LiteralPath $llRoot)) {
    throw "LUCKYLILLIA_ROOT not found: $llRoot"
}

$onebotPort = [int](Get-ConfigValue -Config $config -Key 'ONEBOT_WS_PORT' -Default '6199')
$wsUrl = Get-ConfigValue -Config $config -Key 'ONEBOT_WS_URL' -Default "ws://127.0.0.1:${onebotPort}/ws"
$wsToken = Get-ConfigValue -Config $config -Key 'ONEBOT_WS_TOKEN'
if ($wsToken -eq '') {
    throw 'ONEBOT_WS_TOKEN must not be empty.'
}

$webuiHost = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_WEBUI_HOST' -Default '127.0.0.1'
$webuiPort = [int](Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_WEBUI_PORT' -Default '3080')
$instanceName = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_INSTANCE' -Default 'default'
$ntqqMode = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_NTQQ_MODE' -Default 'direct'
$ntqqProtocol = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_NTQQ_PROTOCOL' -Default 'linux'
$ntqqSignCdn = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_SIGN_CDN' -Default ''
$ntqqQqPath = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_QQ_PATH' -Default ''
$authToken = Get-ConfigValue -Config $config -Key 'LUCKYLILLIA_AUTH_TOKEN' -Default ''

$dataDir = Join-Path $llRoot 'bin\llbot\data'
$instanceDir = Join-Path $dataDir ("instances\$instanceName")
New-Item -ItemType Directory -Force -Path $instanceDir | Out-Null

# 1) 实例基础配置（settings.json）：固定 WebUI 仅监听本机
$settingsPath = Join-Path $instanceDir 'settings.json'
$settings = $null
if (Test-Path -LiteralPath $settingsPath) {
    try {
        $raw = [System.IO.File]::ReadAllText($settingsPath, (New-Object System.Text.UTF8Encoding($false)))
        $settings = $raw | ConvertFrom-Json
    } catch {
        $settings = $null
    }
}
if ($null -eq $settings) {
    $settings = [pscustomobject]@{
        webui = [pscustomobject]@{
            enable = $true
            host   = $webuiHost
            port   = $webuiPort
        }
        log              = $true
        logLevel         = 'info'
        musicCardSignUrl = 'https://ss.xingzhige.com/music_card/card'
        msgCacheExpire   = 120
        ffmpeg           = ''
    }
} else {
    if ($null -eq $settings.PSObject.Properties['webui'] -or $null -eq $settings.webui) {
        $settings | Add-Member -NotePropertyName 'webui' -NotePropertyValue ([pscustomobject]@{
            enable = $true
            host   = $webuiHost
            port   = $webuiPort
        }) -Force
    } else {
        $settings.webui.enable = $true
        $settings.webui.host = $webuiHost
        $settings.webui.port = $webuiPort
    }
}
Write-JsonFile -Path $settingsPath -Value $settings

# 2) 插件与 OneBot 11 反向 WS 配置（plugins.json）
# 注意：绝不写入 autoLoginUin，登录一律由用户在 WebUI 手动完成（避免自动重试触发风控）。
$pluginsPath = Join-Path $instanceDir 'plugins.json'
$pluginsDoc = $null
if (Test-Path -LiteralPath $pluginsPath) {
    try {
        $rawPlugins = [System.IO.File]::ReadAllText($pluginsPath, (New-Object System.Text.UTF8Encoding($false)))
        $pluginsDoc = $rawPlugins | ConvertFrom-Json
    } catch {
        $pluginsDoc = $null
    }
}

$entries = New-Object System.Collections.Generic.List[object]
if ($null -ne $pluginsDoc -and $null -ne $pluginsDoc.PSObject.Properties['entries'] -and $null -ne $pluginsDoc.entries) {
    foreach ($item in @($pluginsDoc.entries)) {
        if ($null -ne $item) {
            $entries.Add($item)
        }
    }
}

# 2a) NTQQ 协议插件
$ntEntry = $entries | Where-Object { $_.name -eq '@luckylillia-dev/plugin-nt-protocol' } | Select-Object -First 1
$ntConfig = [ordered]@{
    mode     = $ntqqMode
    protocol = $ntqqProtocol
}
if ($ntqqSignCdn -ne '') {
    $ntConfig['signCDN'] = $ntqqSignCdn
}
if ($ntqqMode -eq 'native' -and $ntqqQqPath -ne '') {
    $ntConfig['nativeQQ'] = [ordered]@{
        qqPath = $ntqqQqPath
    }
}
if ($null -eq $ntEntry) {
    $entries.Add([pscustomobject]@{
        id     = 'ntqq0001'
        name   = '@luckylillia-dev/plugin-nt-protocol'
        config = [pscustomobject]$ntConfig
    })
} else {
    if ($null -ne $ntEntry.PSObject.Properties['disabled']) {
        $ntEntry.PSObject.Properties.Remove('disabled')
    }
    if ($null -eq $ntEntry.PSObject.Properties['config'] -or $null -eq $ntEntry.config) {
        $ntEntry | Add-Member -NotePropertyName 'config' -NotePropertyValue ([pscustomobject]$ntConfig) -Force
    } else {
        $ntEntry.config | Add-Member -NotePropertyName 'mode' -NotePropertyValue $ntqqMode -Force
        $ntEntry.config | Add-Member -NotePropertyName 'protocol' -NotePropertyValue $ntqqProtocol -Force
        if ($ntqqSignCdn -ne '') {
            $ntEntry.config | Add-Member -NotePropertyName 'signCDN' -NotePropertyValue $ntqqSignCdn -Force
        } elseif ($null -ne $ntEntry.config.PSObject.Properties['signCDN']) {
            $ntEntry.config.PSObject.Properties.Remove('signCDN')
        }
        if ($ntqqMode -eq 'native' -and $ntqqQqPath -ne '') {
            $ntEntry.config | Add-Member -NotePropertyName 'nativeQQ' -NotePropertyValue ([pscustomobject]@{ qqPath = $ntqqQqPath }) -Force
        } elseif ($null -ne $ntEntry.config.PSObject.Properties['nativeQQ']) {
            $ntEntry.config.PSObject.Properties.Remove('nativeQQ')
        }
    }
}

# 2b) OneBot 11 适配器：反向 WS 指向本机 AstrBot
$obEntry = $entries | Where-Object { $_.name -eq '@luckylillia-dev/plugin-onebot11' } | Select-Object -First 1
$wsReverseConn = [pscustomobject]@{
    type                 = 'ws-reverse'
    name                 = 'astrbot'
    enable               = $true
    url                  = $wsUrl
    heartInterval        = 30000
    token                = $wsToken
    reportSelfMessage    = $false
    reportOfflineMessage = $false
    messageFormat        = 'array'
    debug                = $false
}
if ($null -eq $obEntry) {
    $entries.Add([pscustomobject]@{
        id     = 'ob110001'
        name   = '@luckylillia-dev/plugin-onebot11'
        config = [pscustomobject]@{
            connect = @($wsReverseConn)
        }
    })
} else {
    if ($null -ne $obEntry.PSObject.Properties['disabled']) {
        $obEntry.PSObject.Properties.Remove('disabled')
    }
    $connectList = New-Object System.Collections.Generic.List[object]
    $replaced = $false
    if ($null -ne $obEntry.PSObject.Properties['config'] -and $null -ne $obEntry.config -and $null -ne $obEntry.config.PSObject.Properties['connect']) {
        foreach ($c in @($obEntry.config.connect)) {
            if ($null -ne $c -and $c.type -eq 'ws-reverse') {
                if (-not $replaced) {
                    $connectList.Add($wsReverseConn)
                    $replaced = $true
                }
            } elseif ($null -ne $c) {
                $connectList.Add($c)
            }
        }
    }
    if (-not $replaced) {
        $connectList.Add($wsReverseConn)
    }
    if ($null -eq $obEntry.PSObject.Properties['config'] -or $null -eq $obEntry.config) {
        $obEntry | Add-Member -NotePropertyName 'config' -NotePropertyValue ([pscustomobject]@{
            connect = @($connectList.ToArray())
        }) -Force
    } else {
        $obEntry.config | Add-Member -NotePropertyName 'connect' -NotePropertyValue @($connectList.ToArray()) -Force
    }
}

$pluginsOut = [pscustomobject]@{
    version = 1
    entries = @($entries.ToArray())
}
Write-JsonFile -Path $pluginsPath -Value $pluginsOut

# 3) 可选：若 .env 填了 LUCKYLILLIA_AUTH_TOKEN，则同步写入 NTQQ 插件 auth_token.txt
if ($authToken -ne '') {
    $authDir = Join-Path $dataDir 'plugin-data\@luckylillia-dev+plugin-nt-protocol'
    New-Item -ItemType Directory -Force -Path $authDir | Out-Null
    $authPath = Join-Path $authDir 'auth_token.txt'
    [System.IO.File]::WriteAllText($authPath, $authToken, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host "LuckyLillia Auth Token synced: $authPath"
}

Write-Host "LuckyLilliaBot configured: $instanceDir"
Write-Host "  OneBot11 ws-reverse -> $wsUrl"
Write-Host "  WebUI -> http://${webuiHost}:${webuiPort}"
Write-Host "  NTQQ mode -> $ntqqMode (protocol=$ntqqProtocol)"
