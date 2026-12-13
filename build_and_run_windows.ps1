# GooseForge 1-Click Launcher for Windows (x64)
# ZERO dependencies: tidak butuh Git, Visual Studio, Clang, atau Python!
# Cara pakai:
#   powershell -ExecutionPolicy Bypass -File .\build_and_run_windows.ps1

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$GooseVer = "v2026.6"
$BinDir = Join-Path $PSScriptRoot ".goose_bin"
$GooseExe = Get-Command goose -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source

if (-not $GooseExe) {
    $LocalExe = Join-Path $BinDir "goose-$GooseVer-windows-x64\goose.exe"
    if (-not (Test-Path $LocalExe)) {
        Write-Host "[GooseForge] Mengunduh compiler resmi Goose $GooseVer (Windows x64)..." -ForegroundColor Cyan
        New-Item -ItemType Directory -Force -Path $BinDir | Out-Null
        $ZipPath = Join-Path $BinDir "goose.zip"
        $Url = "https://github.com/aardappel/goose/releases/download/$GooseVer/goose-$GooseVer-windows-x64.zip"
        Invoke-WebRequest -Uri $Url -OutFile $ZipPath
        Expand-Archive -Path $ZipPath -DestinationPath $BinDir -Force
        Remove-Item $ZipPath -Force
    }
    $GooseExe = $LocalExe
}

Write-Host "[GooseForge] Compiler Goose siap: $GooseExe" -ForegroundColor Green

$TargetExe = Join-Path $PSScriptRoot "gooseforge.exe"
if (Test-Path $TargetExe) {
    Write-Host "[GooseForge] Membuka GooseForge Native Desktop Studio GUI..." -ForegroundColor Green
    & $TargetExe gui
    exit $LASTEXITCODE
}

# Coba build AOT jika ada MSVC/Clang; kalau tidak ada, langsung jalankan instan lewat Goose JIT!
$HasCC = (Get-Command cl -ErrorAction SilentlyContinue) -or (Get-Command clang -ErrorAction SilentlyContinue)
if ($HasCC) {
    Write-Host "[GooseForge] Mem-build binary native gooseforge.exe..." -ForegroundColor Cyan
    & $GooseExe build (Join-Path $PSScriptRoot "gooseforge.goose")
    if ($LASTEXITCODE -eq 0 -and (Test-Path $TargetExe)) {
        Write-Host "[GooseForge] Membuka GooseForge Native Desktop Studio GUI..." -ForegroundColor Green
        & $TargetExe gui
        exit $LASTEXITCODE
    }
}

Write-Host "[GooseForge] Menjalankan GooseForge Desktop Studio langsung via Goose JIT (tanpa perlu compiler C)..." -ForegroundColor Green
& $GooseExe (Join-Path $PSScriptRoot "gooseforge.goose") -- gui
