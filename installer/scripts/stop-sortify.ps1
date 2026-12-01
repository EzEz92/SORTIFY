# ============================================================================
# 停止 Sortify：關閉後端服務與內附 MongoDB
# ============================================================================
param(
    [string]$AppDir = (Split-Path -Parent $PSScriptRoot),
    [string]$DataDir = (Join-Path $env:LOCALAPPDATA 'Sortify'),
    [switch]$Quiet
)

$RunDir = Join-Path $DataDir 'run'
$MongoPort = 27027
$cfgFile = Join-Path $DataDir 'sortify.json'
if (Test-Path $cfgFile) {
    $cfg = Get-Content -Raw $cfgFile | ConvertFrom-Json
    if ($cfg.mongoPort) { $MongoPort = [int]$cfg.mongoPort }
}

function Get-TrackedProcess([string]$name, [string]$exePath) {
    $pidFile = Join-Path $RunDir "$name.pid"
    if (-not (Test-Path $pidFile)) { return $null }
    $procId = [int](Get-Content $pidFile -ErrorAction SilentlyContinue | Select-Object -First 1)
    Remove-Item $pidFile -Force -ErrorAction SilentlyContinue
    $p = Get-Process -Id $procId -ErrorAction SilentlyContinue
    # 確認 PID 仍屬於本程式，避免誤殺被重複使用的 PID
    if ($p -and $p.Path -and ($p.Path -ieq $exePath)) { return $p }
    return $null
}

$python = Join-Path $AppDir 'backend\.venv\Scripts\python.exe'
$mongod = Join-Path $AppDir 'tools\mongodb\mongod.exe'

# ---------------------------------------------------------------- 後端
$b = Get-TrackedProcess 'backend' $python
if ($b) {
    if (-not $Quiet) { Write-Host '停止後端服務…' }
    Stop-Process -Id $b.Id -Force -ErrorAction SilentlyContinue
}

# ---------------------------------------------------------------- MongoDB（先嘗試正常關閉）
$m = Get-TrackedProcess 'mongod' $mongod
if ($m) {
    if (-not $Quiet) { Write-Host '停止 MongoDB…' }
    if (Test-Path $python) {
        & $python -c "from pymongo import MongoClient
try:
    MongoClient('mongodb://127.0.0.1:$MongoPort', serverSelectionTimeoutMS=3000).admin.command('shutdown')
except Exception:
    pass" 2>$null
    }
    if (-not $m.WaitForExit(15000)) {
        Stop-Process -Id $m.Id -Force -ErrorAction SilentlyContinue
    }
}

if (-not $Quiet) {
    Write-Host 'Sortify 已停止。' -ForegroundColor Green
    Start-Sleep -Seconds 2
}
