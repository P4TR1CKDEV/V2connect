# Build V2connect unified Go core (v2core.dll + v2core-cli.exe) on Windows x64
$ErrorActionPreference = "Stop"

$Root = Split-Path -Parent $PSScriptRoot
$CoreDir = Join-Path $Root "core"
$BuildDir = Join-Path $CoreDir "build\windows-x64"
$BuildTags = "with_gvisor,with_quic,with_wireguard,with_utls"

New-Item -ItemType Directory -Force -Path $BuildDir | Out-Null

Push-Location $CoreDir
try {
    $env:CGO_ENABLED = "1"
    $env:GOOS = "windows"
    $env:GOARCH = "amd64"

    Write-Host "[1/3] Running Go unit tests (tags: $BuildTags)..." -ForegroundColor Cyan
    go test -tags $BuildTags ./...
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    Write-Host "[2/3] Building v2core.dll (C-ABI shared library)..." -ForegroundColor Cyan
    go build -tags $BuildTags -trimpath -ldflags="-s -w" -buildmode=c-shared -o (Join-Path $BuildDir "v2core.dll") ./ffi
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    Write-Host "[3/3] Building v2core-cli.exe..." -ForegroundColor Cyan
    go build -tags $BuildTags -trimpath -ldflags="-s -w" -o (Join-Path $BuildDir "v2core-cli.exe") ./cmd/v2core-cli
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    $WintunSrc = Join-Path $Root "third_party\wintun\wintun.dll"
    if (Test-Path $WintunSrc) {
        Copy-Item $WintunSrc (Join-Path $BuildDir "wintun.dll") -Force
    }

    Write-Host "Build succeeded: $BuildDir" -ForegroundColor Green
}
finally {
    Pop-Location
}
