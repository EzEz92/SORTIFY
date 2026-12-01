# ============================================================================
# 建置 Sortify Windows 安裝程式 (SortifySetup-x.y.z.exe)
#
# 需求：Node.js / npm、Inno Setup 6（winget install JRSoftware.InnoSetup）
# 用法：
#   powershell -ExecutionPolicy Bypass -File installer\build.ps1
#   powershell -ExecutionPolicy Bypass -File installer\build.ps1 -GoogleClientId xxx.apps.googleusercontent.com
# ============================================================================
param(
    [string]$Version = '0.1.0',
    [string]$UvVersion = '0.9.5',
    [string]$MongoVersion = '7.0.14',
    [string]$GoogleClientId = '',
    [switch]$SkipFrontend,
    [string]$IsccPath = ''
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$Root = Split-Path -Parent $PSScriptRoot
$InstallerDir = $PSScriptRoot
$BuildDir = Join-Path $InstallerDir 'build'
$Stage = Join-Path $BuildDir 'stage'
$Cache = Join-Path $BuildDir 'cache'
$Output = Join-Path $InstallerDir 'output'

function Write-Step([string]$msg) { Write-Host "`n==> $msg" -ForegroundColor Cyan }

function Get-Download([string]$url, [string]$dest) {
    if (Test-Path $dest) { Write-Host "使用快取: $(Split-Path -Leaf $dest)"; return }
    Write-Host "下載 $url"
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Invoke-WebRequest -Uri $url -OutFile "$dest.part" -UseBasicParsing
    Move-Item "$dest.part" $dest
}

# ---------------------------------------------------------------- 找 Inno Setup
if (-not $IsccPath) {
    $candidates = @(
        (Get-Command iscc.exe -ErrorAction SilentlyContinue | ForEach-Object Source),
        "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
        "$env:ProgramFiles\Inno Setup 6\ISCC.exe",
        "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe"
    )
    # 從登錄檔找自訂安裝位置（例如 D:\Inno Setup 6）
    foreach ($key in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Inno Setup 6_is1',
                     'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Inno Setup 6_is1',
                     'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Inno Setup 6_is1') {
        $loc = (Get-ItemProperty -Path $key -ErrorAction SilentlyContinue).InstallLocation
        if ($loc) { $candidates += (Join-Path $loc 'ISCC.exe') }
    }
    $candidates = $candidates | Where-Object { $_ -and (Test-Path $_) }
    $IsccPath = $candidates | Select-Object -First 1
}
if (-not $IsccPath) {
    throw '找不到 Inno Setup 6 (ISCC.exe)。請先安裝：winget install JRSoftware.InnoSetup，或用 -IsccPath 指定路徑。'
}

# ---------------------------------------------------------------- 準備目錄
Write-Step '準備建置目錄'
if (Test-Path $Stage) { Remove-Item -Recurse -Force $Stage }
New-Item -ItemType Directory -Force -Path $Stage, $Cache, $Output | Out-Null

# ---------------------------------------------------------------- 前端
$FrontendBuild = Join-Path $Root 'frontend\build'
if (-not $SkipFrontend) {
    Write-Step '建置前端 (npm ci && npm run build)'
    Push-Location (Join-Path $Root 'frontend')
    try {
        # 由後端同源提供頁面，API 走相對路徑 /api/v1；不可帶入開發用的 REACT_APP_API_BASE_URL
        Remove-Item Env:REACT_APP_API_BASE_URL, Env:REACT_APP_API_URL -ErrorAction SilentlyContinue
        if ($GoogleClientId) { $env:REACT_APP_GOOGLE_CLIENT_ID = $GoogleClientId }
        $env:GENERATE_SOURCEMAP = 'false'
        $env:CI = 'false'   # 避免 ESLint 警告被當成錯誤
        & npm ci
        if ($LASTEXITCODE -ne 0) { throw 'npm ci 失敗' }
        & npm run build
        if ($LASTEXITCODE -ne 0) { throw 'npm run build 失敗' }
    } finally { Pop-Location }
}
if (-not (Test-Path (Join-Path $FrontendBuild 'index.html'))) { throw "找不到前端建置結果: $FrontendBuild" }
Copy-Item -Recurse $FrontendBuild (Join-Path $Stage 'frontend')

# ---------------------------------------------------------------- 後端原始碼（只取 git 追蹤的檔案）
Write-Step '複製後端原始碼'
$backendFiles = & git -C $Root ls-files -- backend
if ($LASTEXITCODE -ne 0) { throw 'git ls-files 失敗' }
foreach ($f in $backendFiles) {
    if ($f -match '^backend/(tests|docs)/') { continue }
    $src = Join-Path $Root $f
    if (-not (Test-Path $src)) { continue }   # 已刪除但未提交的檔案
    $dst = Join-Path $Stage $f
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst) | Out-Null
    Copy-Item $src $dst
}

# ---------------------------------------------------------------- uv
Write-Step "下載 uv $UvVersion"
$uvZip = Join-Path $Cache "uv-$UvVersion.zip"
Get-Download "https://github.com/astral-sh/uv/releases/download/$UvVersion/uv-x86_64-pc-windows-msvc.zip" $uvZip
$uvDir = Join-Path $Stage 'tools\uv'
New-Item -ItemType Directory -Force -Path $uvDir | Out-Null
Expand-Archive -Path $uvZip -DestinationPath $uvDir -Force

# ---------------------------------------------------------------- MongoDB
Write-Step "下載 MongoDB $MongoVersion"
$mongoZip = Join-Path $Cache "mongodb-$MongoVersion.zip"
Get-Download "https://fastdl.mongodb.org/windows/mongodb-windows-x86_64-$MongoVersion.zip" $mongoZip
$mongoDir = Join-Path $Stage 'tools\mongodb'
New-Item -ItemType Directory -Force -Path $mongoDir | Out-Null
# 只解壓 mongod.exe 與授權檔（壓縮檔內含 1.6 GB 的 .pdb 除錯檔，不需要）
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [System.IO.Compression.ZipFile]::OpenRead($mongoZip)
try {
    $foundMongod = $false
    foreach ($entry in $zip.Entries) {
        $target = $null
        if ($entry.FullName -match '/bin/mongod\.exe$') { $target = 'mongod.exe'; $foundMongod = $true }
        elseif ($entry.FullName -match '^[^/]+/LICENSE[^/]*$') { $target = 'LICENSE-MongoDB.txt' }
        if ($target) {
            [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, (Join-Path $mongoDir $target), $true)
        }
    }
    if (-not $foundMongod) { throw 'MongoDB 壓縮檔中找不到 mongod.exe' }
} finally { $zip.Dispose() }

# mongod.exe 需要 VC++ 2015-2022 執行階段；以 app-local 方式附在 mongod.exe 旁，
# 讓未安裝 Visual C++ Redistributable 的電腦也能執行
foreach ($dll in 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') {
    $src = Join-Path $env:WINDIR "System32\$dll"
    if (-not (Test-Path $src)) { throw "建置電腦缺少 $dll，請先安裝 Visual C++ Redistributable (x64)" }
    Copy-Item $src $mongoDir
}

# ---------------------------------------------------------------- 腳本 & 圖示
Write-Step '複製啟動腳本與圖示'
Copy-Item -Recurse (Join-Path $InstallerDir 'scripts') (Join-Path $Stage 'scripts')
Copy-Item (Join-Path $Root 'LICENSE') (Join-Path $Stage 'LICENSE.txt')

# 由 logo.png 產生 sortify.ico（PNG 內嵌 ICO，Windows Vista 以上支援）
Add-Type -AssemblyName System.Drawing
$logo = [System.Drawing.Image]::FromFile((Join-Path $Root 'frontend\public\images\logo.png'))
try {
    $size = 256
    $bmp = New-Object System.Drawing.Bitmap $size, $size
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $scale = [Math]::Min($size / $logo.Width, $size / $logo.Height)
    $w = [int]($logo.Width * $scale); $h = [int]($logo.Height * $scale)
    $g.DrawImage($logo, [int](($size - $w) / 2), [int](($size - $h) / 2), $w, $h)
    $g.Dispose()
    $ms = New-Object System.IO.MemoryStream
    $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    $png = $ms.ToArray()
    $icoPath = Join-Path $Stage 'sortify.ico'
    $fs = [System.IO.File]::Create($icoPath)
    $bw = New-Object System.IO.BinaryWriter $fs
    $bw.Write([UInt16]0); $bw.Write([UInt16]1); $bw.Write([UInt16]1)          # ICONDIR
    $bw.Write([byte]0); $bw.Write([byte]0); $bw.Write([byte]0); $bw.Write([byte]0)  # 256x256
    $bw.Write([UInt16]1); $bw.Write([UInt16]32)
    $bw.Write([UInt32]$png.Length); $bw.Write([UInt32]22)
    $bw.Write($png)
    $bw.Close()
} finally { $logo.Dispose() }

# ---------------------------------------------------------------- 編譯安裝程式
Write-Step "編譯安裝程式 ($IsccPath)"
& $IsccPath "/DAppVersion=$Version" "/DStageDir=$Stage" "/DOutputDir=$Output" (Join-Path $InstallerDir 'sortify.iss')
if ($LASTEXITCODE -ne 0) { throw 'Inno Setup 編譯失敗' }

$exe = Join-Path $Output "SortifySetup-$Version.exe"
Write-Host "`n完成！安裝程式: $exe" -ForegroundColor Green
