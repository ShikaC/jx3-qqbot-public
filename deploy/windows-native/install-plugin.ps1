[CmdletBinding()]
param(
    [string]$EnvFile,
    [switch]$NoReload
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$env:PYTHONIOENCODING = 'utf-8'
try {
    [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
} catch {
    # 输出被重定向时设置可能失败，忽略即可
}

# Windows PowerShell 5.1 默认可能只用 TLS 1.0，下载 GitHub 会失败。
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
$config = Read-DotEnv -Path $EnvFile
$astrbotRoot = Get-ConfigValue -Config $config -Key 'ASTRBOT_ROOT' -Default (Join-Path $repoRoot '.runtime\astrbot')
$astrbotRoot = [System.IO.Path]::GetFullPath($astrbotRoot)

$storeDir = Join-Path $astrbotRoot 'data\plugins'
$targetDir = Join-Path $storeDir 'astrbot_plugin_jx3'
$pluginSource = Join-Path $repoRoot 'plugins\astrbot_plugin_jx3'

function Assert-UnderRoot {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][string]$Label
    )
    $full = [System.IO.Path]::GetFullPath($Path)
    $rootFull = [System.IO.Path]::GetFullPath($Root).TrimEnd('\') + '\'
    if (-not $full.StartsWith($rootFull, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "$Label 不在预期目录内，拒绝操作：$full（应在 $rootFull 下）"
    }
    return $full
}

if (-not (Test-Path -LiteralPath $pluginSource -PathType Container)) {
    throw "找不到仓库内的插件快照：$pluginSource"
}
$metadataPath = Join-Path $pluginSource 'metadata.yaml'
if (-not (Test-Path -LiteralPath $metadataPath -PathType Leaf)) {
    throw "插件快照缺少 metadata.yaml：$metadataPath"
}
$pluginVersion = (
    Select-String -LiteralPath $metadataPath -Pattern '^\s*version:\s*(\S+)' |
        Select-Object -First 1
).Matches.Groups[1].Value
if ([string]::IsNullOrWhiteSpace($pluginVersion)) {
    throw "无法从 metadata.yaml 读取插件版本：$metadataPath"
}

New-Item -ItemType Directory -Path $storeDir -Force | Out-Null
Assert-UnderRoot -Path $targetDir -Root $storeDir -Label '插件目录' | Out-Null
$backupPath = $null
if (Test-Path -LiteralPath $targetDir) {
    $backupPath = Join-Path $astrbotRoot ('.plugin-deploy\backups\plugin-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
    New-Item -ItemType Directory -Path (Split-Path -Parent $backupPath) -Force | Out-Null
    Move-Item -LiteralPath $targetDir -Destination $backupPath
    Write-Host "已把旧插件目录备份到：$backupPath"
}

New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
$excludedTopLevel = @(
    '__pycache__',
    '.astrbot-plugin',
    '.git',
    '.venv',
    'data',
    'tests',
    '.codex-tmp'
)
Get-ChildItem -LiteralPath $pluginSource -Force |
    Where-Object { $_.Name -notin $excludedTopLevel } |
    ForEach-Object {
        Copy-Item -LiteralPath $_.FullName -Destination $targetDir -Recurse -Force
    }

# 嵌套目录可能带有运行缓存，安装快照只保留插件源码与资源。
Get-ChildItem -LiteralPath $targetDir -Recurse -Directory -Force |
    Where-Object { $_.Name -eq '__pycache__' } |
    ForEach-Object {
        $cachePath = Assert-UnderRoot -Path $_.FullName -Root $targetDir -Label '缓存目录'
        [System.IO.Directory]::Delete($cachePath, $true)
    }

Write-Host ''
Write-Host '剑三插件已安装：' -ForegroundColor Green
Write-Host "  $targetDir"
Write-Host "版本：$pluginVersion（仓库内快照）"
Write-Host '来自上游 qsc20001102/astrbot_plugin_jx3，保留原作者与 AGPL-3.0 许可。'
Write-Host 'AstrBot 自带的「更新插件」可能升级到未经验证的上游版本；如需恢复固定版本，请重新运行本脚本。'
if (-not $NoReload) {
    Write-Host '重启或重载 AstrBot 后生效。'
}
