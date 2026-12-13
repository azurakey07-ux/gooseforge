# GooseForge 1-Click Installer, Builder & GUI Launcher for Windows (x64)
# Cara pakai: Klik kanan -> Run with PowerShell, atau jalankan di PowerShell:
#   powershell -ExecutionPolicy Bypass -File .\build_and_run_windows.ps1

$ErrorActionPreference = "Stop"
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
if (-not (Test-Path $TargetExe)) {
    Write-Host "[GooseForge] Mem-build binary native gooseforge.exe (CLI + SDL3/Nuklear GUI)..." -ForegroundColor Cyan
    & $GooseExe build (Join-Path $PSScriptRoot "gooseforge.goose")
    if ($LASTEXITCODE -ne 0) {
        Write-Host "[GooseForge] Build AOT butuh Visual Studio / Clang di Windows. Menjalankan via Goose JIT langsung..." -ForegroundColor Yellow
        & $GooseExe run (Join-Path $PSScriptRoot "gooseforge.goose") -- gui
        exit $LASTEXITCODE
    }
}

Write-Host "[GooseForge] Membuka GooseForge Native Desktop Studio GUI..." -ForegroundColor Green
& $TargetExe gui
