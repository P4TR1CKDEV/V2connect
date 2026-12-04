# Cross-compiles Go v2core into Android libv2core.so (arm64-v8a + armeabi-v7a)
# and builds the release Android APK -> dist/V2connect.apk
$ErrorActionPreference = "Stop"

$Root = Split-Path -Parent $PSScriptRoot
$CoreDir = Join-Path $Root "core"
$AppDir = Join-Path $Root "app"
$JniDir = Join-Path $AppDir "android\app\src\main\jniLibs"
$DistDir = Join-Path $Root "dist"

$NdkRoot = "C:\Users\imran\AppData\Local\Android\Sdk\ndk\30.0.16248370"
$ToolchainBin = Join-Path $NdkRoot "toolchains\llvm\prebuilt\windows-x86_64\bin"

$env:Path = "C:\Users\imran\go-sdk\go\bin;C:\Users\imran\flutter\bin;$ToolchainBin;$env:Path"
$Tags = "with_gvisor,with_quic,with_wireguard,with_utls"

Push-Location $CoreDir
try {
    # 1. arm64-v8a
    Write-Host "[1/3] Compiling libv2core.so for Android arm64-v8a..." -ForegroundColor Cyan
    $Arm64Out = Join-Path $JniDir "arm64-v8a"
    New-Item -ItemType Directory -Force -Path $Arm64Out | Out-Null
    $env:GOOS = "android"
    $env:GOARCH = "arm64"
    $env:CGO_ENABLED = "1"
    $env:CC = Join-Path $ToolchainBin "aarch64-linux-android26-clang.cmd"
    go build -tags $Tags -buildmode=c-shared -ldflags="-s -w" -o (Join-Path $Arm64Out "libv2core.so") ./ffi
    if ($LASTEXITCODE -ne 0) { throw "arm64-v8a libv2core.so build failed" }

    # 2. armeabi-v7a
    Write-Host "[2/3] Compiling libv2core.so for Android armeabi-v7a..." -ForegroundColor Cyan
    $Arm32Out = Join-Path $JniDir "armeabi-v7a"
    New-Item -ItemType Directory -Force -Path $Arm32Out | Out-Null
    $env:GOOS = "android"
    $env:GOARCH = "arm"
    $env:GOARM = "7"
    $env:CGO_ENABLED = "1"
    $env:CC = Join-Path $ToolchainBin "armv7a-linux-androideabi26-clang.cmd"
    go build -tags $Tags -buildmode=c-shared -ldflags="-s -w" -o (Join-Path $Arm32Out "libv2core.so") ./ffi
    if ($LASTEXITCODE -ne 0) { throw "armeabi-v7a libv2core.so build failed" }
} finally {
    Remove-Item Env:GOOS,Env:GOARCH,Env:GOARM,Env:CC -ErrorAction SilentlyContinue
    Pop-Location
}

Write-Host "[3/3] Building Flutter Android Release APK..." -ForegroundColor Cyan
Push-Location $AppDir
try {
    flutter build apk --release
    if ($LASTEXITCODE -ne 0) { throw "flutter build apk --release failed" }
} finally {
    Pop-Location
}

New-Item -ItemType Directory -Force -Path $DistDir | Out-Null
$BuiltApk = Join-Path $AppDir "build\app\outputs\flutter-apk\app-release.apk"
$OutApk = Join-Path $DistDir "V2connect.apk"
Copy-Item $BuiltApk $OutApk -Force
$mb = [math]::Round((Get-Item $OutApk).Length / 1MB, 2)
Write-Host "SUCCESS! Android APK ready: $OutApk ($mb MB)" -ForegroundColor Green
