# Builds a single-file all-in-one Windows executable: dist/V2connect.exe
# Contains v2connect.exe + v2core.dll + wintun.dll + flutter_windows.dll + data/ in ONE .exe!
$ErrorActionPreference = "Stop"

$Root = Split-Path -Parent $PSScriptRoot
$AppDir = Join-Path $Root "app"
$ReleaseDir = Join-Path $AppDir "build\windows\x64\runner\Release"
$PackagerDir = Join-Path $Root "scripts\packager"
$DistDir = Join-Path $Root "dist"
$OutExe = Join-Path $DistDir "V2connect.exe"

$env:Path = "C:\Users\imran\go-sdk\go\bin;C:\Users\imran\flutter\bin;C:\Users\imran\AppData\Local\Microsoft\WinGet\Links;$env:Path"

Stop-Process -Name v2connect -Force -ErrorAction SilentlyContinue
Stop-Process -Name V2connect -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 400

Write-Host "[1/4] Building Flutter Windows Release..." -ForegroundColor Cyan
Push-Location $AppDir
try {
    flutter build windows --release
    if ($LASTEXITCODE -ne 0) { throw "flutter build windows --release failed" }
} finally {
    Pop-Location
}

Write-Host "[2/4] Compressing Release runtime into embedded bundle..." -ForegroundColor Cyan
$PayloadZip = Join-Path $PackagerDir "payload.zip"
if (Test-Path $PayloadZip) { Remove-Item $PayloadZip -Force }
python -c "
import os, zipfile, sys
src, dst = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(dst, 'w', zipfile.ZIP_DEFLATED, compresslevel=6) as zf:
    for root, _, files in os.walk(src):
        for fn in files:
            full = os.path.join(root, fn)
            rel = os.path.relpath(full, src).replace(os.sep, '/')
            zf.write(full, rel)
" $ReleaseDir $PayloadZip
if ($LASTEXITCODE -ne 0) { throw "payload.zip creation failed" }

Write-Host "[3/4] Embedding purple V2connect icon resource..." -ForegroundColor Cyan
Push-Location $PackagerDir
try {
    $Syso = Join-Path $PackagerDir "resource_windows_amd64.syso"
    if (Get-Command windres -ErrorAction SilentlyContinue) {
        windres -i resource.rc -o $Syso -O coff
        if ($LASTEXITCODE -ne 0) { throw "windres failed" }
    }

    Write-Host "[4/4] Compiling single-file standalone dist\V2connect.exe..." -ForegroundColor Cyan
    New-Item -ItemType Directory -Force -Path $DistDir | Out-Null
    $env:GOOS = "windows"
    $env:GOARCH = "amd64"
    $env:CGO_ENABLED = "0"
    go build -ldflags="-H=windowsgui -s -w" -o $OutExe .
    if ($LASTEXITCODE -ne 0) { throw "go build single-file exe failed" }
} finally {
    Pop-Location
}

$mb = [math]::Round((Get-Item $OutExe).Length / 1MB, 2)
Write-Host "SUCCESS! Single-file executable ready: $OutExe ($mb MB)" -ForegroundColor Green
