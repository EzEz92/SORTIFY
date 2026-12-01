# ============================================================================
# Sortify 啟動器：啟動內附 MongoDB 與後端服務（背景執行），完成後開啟瀏覽器
# ============================================================================
param(
    [string]$AppDir = (Split-Path -Parent $PSScriptRoot),
    [string]$DataDir = (Join-Path $env:LOCALAPPDATA 'Sortify'),
    [switch]$NoBrowser
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$Host.UI.RawUI.WindowTitle = 'Sortify AI Assistant'

$cfgFile = Join-Path $DataDir 'sortify.json'
$Port = 8000; $MongoPort = 27027
if (Test-Path $cfgFile) {
    $cfg = Get-Content -Raw $cfgFile | ConvertFrom-Json
    if ($cfg.port) { $Port = [int]$cfg.port }
    if ($cfg.mongoPort) { $MongoPort = [int]$cfg.mongoPort }
}

$BackendDir = Join-Path $AppDir 'backend'
$Python = Join-Path $BackendDir '.venv\Scripts\python.exe'
$Mongod = Join-Path $AppDir 'tools\mongodb\mongod.exe'
$LogDir = Join-Path $DataDir 'logs'
$RunDir = Join-Path $DataDir 'run'
$Url = "http://localhost:$Port"
foreach ($d in $LogDir, $RunDir, (Join-Path $DataDir 'mongodb')) { New-Item -ItemType Directory -Force -Path $d | Out-Null }

function Test-Port([int]$p) {
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $ar = $client.BeginConnect('127.0.0.1', $p, $null, $null)
        return ($ar.AsyncWaitHandle.WaitOne(300) -and $client.Connected)
    } catch { return $false } finally { $client.Close() }
}

function Test-Backend {
    try {
        $r = Invoke-WebRequest -Uri "http://127.0.0.1:$Port/" -UseBasicParsing -TimeoutSec 3
        return $r.StatusCode -eq 200
    } catch { return $false }
}

function Exit-WithError([string]$msg, [string]$log) {
    Write-Host ''
    Write-Host $msg -ForegroundColor Red
    if ($log -and (Test-Path $log)) {
        Write-Host "---- $log（最後 30 行）----"
        Get-Content $log -Tail 30
    }
    Read-Host '按 Enter 關閉'
    exit 1
}

Write-Host 'Sortify AI Assistant' -ForegroundColor Green

if (-not (Test-Path $Python)) {
    Exit-WithError 'Python 環境尚未安裝完成，請從開始功能表執行「Sortify 修復安裝」。' (Join-Path $LogDir 'install.log')
}

if (Test-Backend) {
    Write-Host 'Sortify 已在執行中，開啟瀏覽器…'
    if (-not $NoBrowser) { Start-Process $Url }
    exit 0
}

# ---------------------------------------------------------------- MongoDB
if (Test-Port $MongoPort) {
    Write-Host "MongoDB 已在連接埠 $MongoPort 執行"
} else {
    Write-Host "啟動 MongoDB（連接埠 $MongoPort）…"
    $mongoLog = Join-Path $LogDir 'mongod.log'
    $p = Start-Process -FilePath $Mongod -WindowStyle Hidden -PassThru -ArgumentList @(
        '--dbpath', "`"$(Join-Path $DataDir 'mongodb')`"",
        '--port', $MongoPort,
        '--bind_ip', '127.0.0.1',
        '--logpath', "`"$mongoLog`"", '--logappend'
    )
    $p.Id | Set-Content (Join-Path $RunDir 'mongod.pid')
    $deadline = (Get-Date).AddSeconds(60)
    while (-not (Test-Port $MongoPort)) {
        if ($p.HasExited) { Exit-WithError "MongoDB 啟動失敗（代碼 $($p.ExitCode)）" $mongoLog }
        if ((Get-Date) -gt $deadline) { Exit-WithError 'MongoDB 啟動逾時' $mongoLog }
        Start-Sleep -Milliseconds 500
    }
}

# ---------------------------------------------------------------- 後端
if (Test-Port $Port) {
    Exit-WithError "連接埠 $Port 已被其他程式佔用，請關閉該程式後再試。" $null
}

Write-Host "啟動後端服務（連接埠 $Port）…"
$env:FRONTEND_DIST = Join-Path $AppDir 'frontend'
$env:PYTHONUTF8 = '1'
$env:PYTHONIOENCODING = 'utf-8'
$outLog = Join-Path $LogDir 'backend.log'
$errLog = Join-Path $LogDir 'backend-error.log'
$b = Start-Process -FilePath $Python -WorkingDirectory $BackendDir -WindowStyle Hidden -PassThru `
    -RedirectStandardOutput $outLog -RedirectStandardError $errLog `
    -ArgumentList @('-m', 'uvicorn', 'app.main:app', '--host', '127.0.0.1', '--port', $Port)
$b.Id | Set-Content (Join-Path $RunDir 'backend.pid')

Write-Host '等待服務就緒（第一次啟動需載入 AI 模型，可能需要數分鐘）' -NoNewline
$deadline = (Get-Date).AddMinutes(15)
while (-not (Test-Backend)) {
    if ($b.HasExited) { Write-Host ''; Exit-WithError "後端啟動失敗（代碼 $($b.ExitCode)）" $errLog }
    if ((Get-Date) -gt $deadline) { Write-Host ''; Exit-WithError '後端啟動逾時' $errLog }
    Write-Host '.' -NoNewline
    Start-Sleep -Seconds 2
}

Write-Host ''
Write-Host "Sortify 已啟動: $Url" -ForegroundColor Green
Write-Host '要關閉服務，請從開始功能表執行「停止 Sortify」。'
if (-not $NoBrowser) { Start-Process $Url }
Start-Sleep -Seconds 3
