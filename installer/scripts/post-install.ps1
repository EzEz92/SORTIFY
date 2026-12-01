# ============================================================================
# Sortify 安裝後設定腳本（由安裝程式自動執行，也可從開始功能表「修復安裝」重新執行）
#  1. 產生 / 更新 backend\.env
#  2. 使用內附的 uv 安裝 Python 3.12 與所有後端依賴
#  3. 預先下載 Embedding 模型（失敗不影響安裝）
# ============================================================================
param(
    [string]$AppDir = (Split-Path -Parent $PSScriptRoot),
    [string]$DataDir = (Join-Path $env:LOCALAPPDATA 'Sortify'),
    [string]$KeyFile = '',
    [int]$Port = 8000,
    [int]$MongoPort = 27027,
    [switch]$Pause
)

$ErrorActionPreference = 'Stop'
$PythonVersion = '3.12'

$LogDir = Join-Path $DataDir 'logs'
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
Start-Transcript -Path (Join-Path $LogDir 'install.log') -Append | Out-Null

function Write-Step([string]$msg) {
    Write-Host ''
    Write-Host "==> $msg" -ForegroundColor Cyan
}

function Set-EnvValue([string[]]$lines, [string]$key, [string]$value) {
    $found = $false
    $result = foreach ($line in $lines) {
        if ($line -match "^\s*$([regex]::Escape($key))\s*=") {
            $found = $true
            "$key=$value"
        } else {
            $line
        }
    }
    if (-not $found) { $result = @($result) + "$key=$value" }
    return , @($result)
}

function New-SecretKey {
    $bytes = New-Object byte[] 32
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    return (($bytes | ForEach-Object { $_.ToString('x2') }) -join '')
}

$exitCode = 0
try {
    $BackendDir = Join-Path $AppDir 'backend'
    $Uv = Join-Path $AppDir 'tools\uv\uv.exe'
    $EnvFile = Join-Path $BackendDir '.env'
    $ToPosix = { param($p) $p -replace '\\', '/' }

    Write-Host 'Sortify AI Assistant 安裝設定' -ForegroundColor Green
    Write-Host "程式目錄: $AppDir"
    Write-Host "資料目錄: $DataDir"

    # ------------------------------------------------------------------ 資料夾
    foreach ($sub in 'mongodb', 'chromadb', 'uploads', 'logs', 'run') {
        New-Item -ItemType Directory -Force -Path (Join-Path $DataDir $sub) | Out-Null
    }

    # ------------------------------------------------------------------ .env
    Write-Step '產生設定檔 backend\.env'
    $apiKey = ''
    if ($KeyFile -and (Test-Path $KeyFile)) {
        $apiKey = (Get-Content -Raw -Path $KeyFile).Trim()
        Remove-Item -Force $KeyFile -ErrorAction SilentlyContinue
    }

    if (Test-Path $EnvFile) {
        Write-Host '已存在 .env，保留現有設定（僅更新路徑與連接埠）'
        $lines = Get-Content -Path $EnvFile -Encoding UTF8
    } else {
        $lines = Get-Content -Path (Join-Path $BackendDir 'example.env') -Encoding UTF8
        $lines = Set-EnvValue $lines 'SECRET_KEY' (New-SecretKey)
        $lines = Set-EnvValue $lines 'REDIS_ENABLED' 'False'
        $lines = Set-EnvValue $lines 'DEBUG' 'False'
    }
    if ($apiKey) { $lines = Set-EnvValue $lines 'GOOGLE_API_KEY' $apiKey }

    $lines = Set-EnvValue $lines 'MONGODB_URL' "mongodb://127.0.0.1:$MongoPort"
    $lines = Set-EnvValue $lines 'VECTOR_DB_PATH' (& $ToPosix (Join-Path $DataDir 'chromadb'))
    $lines = Set-EnvValue $lines 'UPLOAD_DIR' (& $ToPosix (Join-Path $DataDir 'uploads'))
    $lines = Set-EnvValue $lines 'GOOGLE_REDIRECT_URI' "http://localhost:$Port/auth/gmail-callback"
    $lines = Set-EnvValue $lines 'ALLOWED_ORIGINS' "[""http://localhost:$Port"",""http://127.0.0.1:$Port""]"

    # 寫入 UTF-8（無 BOM），避免 pydantic-settings 讀到 BOM
    [System.IO.File]::WriteAllLines($EnvFile, [string[]]$lines, (New-Object System.Text.UTF8Encoding($false)))

    # 啟動器使用的設定
    @{ port = $Port; mongoPort = $MongoPort } | ConvertTo-Json |
        Set-Content -Path (Join-Path $DataDir 'sortify.json') -Encoding UTF8

    # ------------------------------------------------------------------ Python 依賴
    Write-Step "安裝 Python $PythonVersion 與後端依賴（含 PyTorch，約 3~5 GB，請耐心等候）"
    $env:UV_PYTHON_INSTALL_DIR = Join-Path $AppDir 'python'
    $env:UV_CACHE_DIR = Join-Path $AppDir '.uv-cache'
    $env:UV_PYTHON_PREFERENCE = 'only-managed'
    $env:UV_LINK_MODE = 'copy'
    $env:UV_HTTP_TIMEOUT = '300'

    & $Uv sync --frozen --python $PythonVersion --project $BackendDir
    if ($LASTEXITCODE -ne 0) { throw "uv sync 失敗（代碼 $LASTEXITCODE），請檢查網路連線後從開始功能表執行「修復安裝」" }

    Write-Step '清理下載快取'
    & $Uv cache clean | Out-Null

    # ------------------------------------------------------------------ Embedding 模型
    Write-Step '預先下載 Embedding 模型（失敗時會在第一次啟動時下載）'
    $python = Join-Path $BackendDir '.venv\Scripts\python.exe'
    $model = (($lines | Where-Object { $_ -match '^\s*EMBEDDING_MODEL\s*=' }) -replace '^\s*EMBEDDING_MODEL\s*=\s*', '' | Select-Object -First 1)
    if (-not $model) { $model = 'paraphrase-multilingual-mpnet-base-v2' }
    & $python -c "from sentence_transformers import SentenceTransformer; SentenceTransformer('$model', device='cpu')"
    if ($LASTEXITCODE -ne 0) { Write-Warning 'Embedding 模型預先下載失敗，將於第一次啟動時下載。' }

    Write-Host ''
    Write-Host '安裝設定完成！' -ForegroundColor Green
} catch {
    $exitCode = 1
    Write-Host ''
    Write-Host "安裝設定失敗: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "詳細記錄: $(Join-Path $LogDir 'install.log')"
} finally {
    Stop-Transcript | Out-Null
}
if ($Pause) { Read-Host '按 Enter 關閉' | Out-Null }
exit $exitCode
