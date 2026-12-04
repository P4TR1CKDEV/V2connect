# V2connect

Native, zero-web cross-platform multi-protocol tunneling client inspired by NetMod with NPV/DarkTunnel-grade startup speed.

## Architecture

- **`core/` (`v2core`)** — Single unified Go engine compiled to `v2core.dll` (Windows), `libv2core.so` (Linux & Android).
  - Native in-memory local HTTP + SOCKS5 proxy, Windows WinINET System Proxy manager, NetMod HTTP Payload Injector & Response Replacer, and `.vc` encrypted config engine (`ChaCha20-Poly1305` + `Argon2id` + `Ed25519` + HWID & expiry locks).
  - Optimistic <200 ms startup with non-blocking async connectivity verification.
- **`app/` (`v2connect`)** — Native AOT Flutter desktop & mobile UI communicating directly with `v2core` over `dart:ffi` (zero WebView, zero local HTTP IPC).

## Quick Build & Test (Windows)

### 1. Build Unified Go Core (`v2core.dll` + `v2core-cli.exe`)
```powershell
.\scripts\build_core_windows.ps1
```

### 2. Run Flutter Widget & Live `dart:ffi` Integration Tests
```powershell
cd app
flutter test
```

### 3. Build & Run Native Windows Desktop App
Requires **Visual Studio 2022 Build Tools** with the **Desktop development with C++** workload:
```powershell
# Run in an Administrator PowerShell if not yet installed:
winget install --id Microsoft.VisualStudio.2022.BuildTools --exact --accept-source-agreements --accept-package-agreements --override "--wait --passive --norestart --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended"
```
Then build and launch:
```powershell
cd app
flutter run -d windows
```
