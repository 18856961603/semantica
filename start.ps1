<#
.SYNOPSIS
    一键启动 COWIN / Semantica 知识图谱服务（含依赖的 LDAP 栈）。

.DESCRIPTION
    默认动作：确保 Docker 可用 -> 确保 LDAP 在跑 -> 启动 semantica -> 等健康检查通过。

    本目录的 .env 里已设置 COMPOSE_FILE，所以 docker compose 会自动合并：
        docker-compose.yml
        docker-compose.override.yml   (本地覆盖：SEMANTICA_ADMIN_USERS 等)
        docker-compose.build.yml      (补回 build: 段)
    不需要再手写 -f 参数。

.PARAMETER Build
    强制重新构建 explorer 镜像（改了代码后用，约 3-10 分钟）。

.PARAMETER Down
    停止 semantica 栈（保留数据卷）。加 -Ldap 一起停 LDAP。

.PARAMETER Ldap
    配合 -Down 使用，同时停止 LDAP 栈。

.PARAMETER Status
    只打印当前状态，不做任何变更。
#>
[CmdletBinding()]
param(
    [switch]$Build,
    [switch]$Down,
    [switch]$Ldap,
    [switch]$Status
)

$ErrorActionPreference = 'Continue'

$here    = $PSScriptRoot
$ldapDir = Join-Path (Split-Path $here -Parent) 'ldap'

function Write-Step ($m) { Write-Host "==> $m" -ForegroundColor Cyan }
function Write-Ok   ($m) { Write-Host "    $m" -ForegroundColor Green }
function Write-Note ($m) { Write-Host "    $m" -ForegroundColor Yellow }

# docker 会把进度写到 stderr；Windows PowerShell 5.1 会把原生命令的 stderr
# 包装成 ErrorRecord 塞进输出流，直接 Out-Host 会冒出 "powershell : xxx" 的噪音。
# 所以统一走这个 helper：把每条输出转成字符串再交给 Write-Host。
function Invoke-Docker {
    $out  = & docker @args 2>&1
    $code = $LASTEXITCODE
    foreach ($line in $out) { Write-Host ("$line") }
    return $code
}

function Get-DockerValue([string[]]$dockerArgs) {
    $v = & docker @dockerArgs 2>$null
    if ($LASTEXITCODE -ne 0) { return '' }
    return ("$v").Trim()
}

# --- 0. Docker 守护进程 -----------------------------------------------------
$engine = Get-DockerValue @('version', '--format', '{{.Server.Version}}')
if (-not $engine) {
    Write-Host 'Docker 未运行，请先启动 Docker Desktop 后重试。' -ForegroundColor Red
    exit 1
}

# --- 状态 -------------------------------------------------------------------
if ($Status) {
    Write-Step "Docker engine $engine"
    Push-Location $here
    $null = Invoke-Docker compose ps
    Pop-Location
    if (Test-Path $ldapDir) {
        Write-Step 'LDAP'
        Push-Location $ldapDir
        $null = Invoke-Docker compose ps
        Pop-Location
    }
    exit 0
}

# --- 停止 -------------------------------------------------------------------
if ($Down) {
    Push-Location $here
    Write-Step '停止 semantica'
    $null = Invoke-Docker compose down
    Pop-Location
    if ($Ldap -and (Test-Path $ldapDir)) {
        Push-Location $ldapDir
        Write-Step '停止 LDAP'
        $null = Invoke-Docker compose down
        Pop-Location
    }
    Write-Ok '已停止（数据卷保留）'
    exit 0
}

# --- 1. LDAP 依赖 -----------------------------------------------------------
if (Test-Path $ldapDir) {
    $ldapState = Get-DockerValue @('inspect', '--format', '{{.State.Status}}', 'openldap')
    if ($ldapState -ne 'running') {
        Write-Step '启动 LDAP 栈'
        Push-Location $ldapDir
        $null = Invoke-Docker compose up -d
        Pop-Location
        $ldapState = Get-DockerValue @('inspect', '--format', '{{.State.Status}}', 'openldap')
    } else {
        Write-Step 'LDAP 已在运行'
    }
    Write-Ok "openldap: $ldapState"
} else {
    Write-Note "未找到 LDAP 目录 $ldapDir，跳过"
}

# --- 2. semantica -----------------------------------------------------------
Push-Location $here
if ($Build) {
    Write-Step '构建并启动 semantica（约 3-10 分钟）'
    $composeExit = Invoke-Docker compose up -d --build
} else {
    Write-Step '启动 semantica'
    $composeExit = Invoke-Docker compose up -d
}
if ($composeExit -ne 0) {
    Pop-Location
    Write-Host "docker compose 退出码 $composeExit，见上方输出。" -ForegroundColor Red
    exit 1
}

# --- 3. 等健康检查 ----------------------------------------------------------
Write-Step '等待 explorer 健康检查'
$health = 'unknown'
for ($i = 1; $i -le 30; $i++) {
    Start-Sleep -Seconds 3
    $health = Get-DockerValue @('inspect', '--format', '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}', 'semantica-explorer')
    if ($health -eq 'healthy' -or $health -eq 'unhealthy' -or $health -eq 'exited') { break }
}

Write-Step '结果'
$null = Invoke-Docker compose ps --format 'table {{.Name}}\t{{.Status}}\t{{.Ports}}'
Pop-Location

Write-Host ''
if ($health -eq 'healthy') {
    Write-Ok 'explorer healthy'
    Write-Host ''
    Write-Host '  Semantica Explorer : http://localhost:10083'
    Write-Host '  phpLDAPadmin       : http://localhost:10081'
    Write-Host '  管理员登录         : 用户名 admin + LDAP 口令，记得选「企业域」tab'
    exit 0
}

Write-Note "explorer 状态: $health"
Write-Host '  排查: docker compose logs -f explorer'
exit 1
