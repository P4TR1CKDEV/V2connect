# Cross-compiles Go v2core into stripped Android libv2core.so (arm64-v8a + armeabi-v7a)
# and builds compact compressed split-ABI APKs -> dist/V2connect-arm64-v8a.apk & dist/V2connect-armeabi-v7a.apk
$ErrorActionPreference = "Stop"

$Root = Split-Path -Parent $PSScriptRoot
$CoreDir = Join-Path $Root "core"
$AppDir = Join-Path $Root "app"
$JniDir = Join-Path $AppDir "android\app\src\main\jniLibs"
$DistDir = Join-Path $Root "dist"

$NdkRoot = "C:\Users\imran\AppData\Local\Android\Sdk\ndk\30.0.16248370"
$ToolchainBin = Join-Path $NdkRoot "toolchains\llvm\prebuilt\windows-x86_64\bin"
$StripBin = Join-Path $ToolchainBin "llvm-strip.exe"

$env:Path = "C:\Users\imran\go-sdk\go\bin;C:\Users\imran\flutter\bin;$ToolchainBin;$env:Path"
# Android uses Kotlin VpnService rather than gVisor desktop TUN, saving ~12MB per ABI
# while keeping every protocol (VLESS, VMess, Trojan, SS, Hysteria2, WireGuard, SSH, DNSTT, UDP Custom).
$Tags = "with_quic,with_wireguard,with_utls"

Push-Location $CoreDir
try {
    # 1. arm64-v8a
    Write-Host "[1/3] Compiling compact libv2core.so for Android arm64-v8a..." -ForegroundColor Cyan
    $Arm64Out = Join-Path $JniDir "arm64-v8a"
    New-Item -ItemType Directory -Force -Path $Arm64Out | Out-Null
    $Arm64So = Join-Path $Arm64Out "libv2core.so"
    $env:GOOS = "android"
    $env:GOARCH = "arm64"
    $env:CGO_ENABLED = "1"
    $env:CC = Join-Path $ToolchainBin "aarch64-linux-android26-clang.cmd"
    go build -tags $Tags -trimpath -buildmode=c-shared -ldflags="-s -w -buildid=" -o $Arm64So ./ffi
    if ($LASTEXITCODE -ne 0) { throw "arm64-v8a libv2core.so build failed" }
    if (Test-Path $StripBin) { & $StripBin --strip-unneeded $Arm64So }

    # 2. armeabi-v7a
    Write-Host "[2/3] Compiling compact libv2core.so for Android armeabi-v7a..." -ForegroundColor Cyan
    $Arm32Out = Join-Path $JniDir "armeabi-v7a"
    New-Item -ItemType Directory -Force -Path $Arm32Out | Out-Null
    $Arm32So = Join-Path $Arm32Out "libv2core.so"
    $env:GOOS = "android"
    $env:GOARCH = "arm"
    $env:GOARM = "7"
    $env:CGO_ENABLED = "1"
    $env:CC = Join-Path $ToolchainBin "armv7a-linux-androideabi26-clang.cmd"
    go build -tags $Tags -trimpath -buildmode=c-shared -ldflags="-s -w -buildid=" -o $Arm32So ./ffi
    if ($LASTEXITCODE -ne 0) { throw "armeabi-v7a libv2core.so build failed" }
    if (Test-Path $StripBin) { & $StripBin --strip-unneeded $Arm32So }
} finally {
    Remove-Item Env:GOOS,Env:GOARCH,Env:GOARM,Env:CC -ErrorAction SilentlyContinue
    Pop-Location
}

Write-Host "[3/3] Building compact compressed Flutter Android Release APKs (--split-per-abi)..." -ForegroundColor Cyan
Push-Location $AppDir
try {
    flutter build apk --release --split-per-abi --target-platform android-arm64,android-arm
    if ($LASTEXITCODE -ne 0) { throw "flutter build apk --release --split-per-abi failed" }
} finally {
    Pop-Location
}

New-Item -ItemType Directory -Force -Path $DistDir | Out-Null
$ApkDir = Join-Path $AppDir "build\app\outputs\flutter-apk"
$Arm64Apk = Join-Path $DistDir "V2connect-arm64-v8a.apk"
$Arm32Apk = Join-Path $DistDir "V2connect-armeabi-v7a.apk"

Copy-Item (Join-Path $ApkDir "app-arm64-v8a-release.apk") $Arm64Apk -Force
Copy-Item (Join-Path $ApkDir "app-armeabi-v7a-release.apk") $Arm32Apk -Force
# Remove old bloated fat universal APK if present
Remove-Item (Join-Path $DistDir "V2connect.apk") -Force -ErrorAction SilentlyContinue

$mb64 = [math]::Round((Get-Item $Arm64Apk).Length / 1MB, 2)
$mb32 = [math]::Round((Get-Item $Arm32Apk).Length / 1MB, 2)
Write-Host "SUCCESS! Compact APKs ready:" -ForegroundColor Green
Write-Host "  arm64-v8a   (modern phones): $Arm64Apk ($mb64 MB)" -ForegroundColor Green
Write-Host "  armeabi-v7a (older 32-bit) : $Arm32Apk ($mb32 MB)" -ForegroundColor Green
