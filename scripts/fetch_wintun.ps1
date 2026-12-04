# Fetches official Wintun (WireGuard Windows TUN driver) DLL for Windows x64
$ErrorActionPreference = "Stop"

$Root = Split-Path -Parent $PSScriptRoot
$OutDir = Join-Path $Root "third_party\wintun"
$TargetDll = Join-Path $OutDir "wintun.dll"

if (Test-Path $TargetDll) {
    Write-Host "wintun.dll already present at $TargetDll" -ForegroundColor Green
    exit 0
}

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$ZipPath = Join-Path $env:TEMP "wintun-0.14.1.zip"
$ExtractDir = Join-Path $env:TEMP "wintun-extract"

Write-Host "Downloading official wintun 0.14.1..." -ForegroundColor Cyan
curl.exe -fL -o $ZipPath "https://www.wintun.net/builds/wintun-0.14.1.zip"

if (Test-Path $ExtractDir) { Remove-Item -Recurse -Force $ExtractDir }
New-Item -ItemType Directory -Force -Path $ExtractDir | Out-Null
tar.exe -xf $ZipPath -C $ExtractDir

Copy-Item (Join-Path $ExtractDir "wintun\bin\amd64\wintun.dll") $TargetDll -Force
Copy-Item $TargetDll (Join-Path $Root "core\build\windows-x64\wintun.dll") -Force -ErrorAction SilentlyContinue

Write-Host "Installed wintun.dll -> $TargetDll" -ForegroundColor Green
