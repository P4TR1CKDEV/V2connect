# V2connect

A 100% native, zero-web cross-platform multi-protocol tunneling & custom-payload VPN client inspired by NetMod PC with NPV/DarkTunnel-grade startup speed.

## Features

- **Unified Native Go Core (`v2core`)** — Embedded `sing-box` (`VLESS`, `VMess`, `Trojan`, `Shadowsocks / SS-2022`, `Hysteria2`, `WireGuard`, `SOCKS`, `Raw JSON`) + pure-Go `SSH` (Direct / TLS-SNI / uTLS / WebSocket / HTTP Proxy + NetMod Payload Macros & HTTP Response Replacer), `DNSTT` (SlowDNS), and `UDP Custom`.
- **Encrypted `.vc` Config Files** — `XChaCha20-Poly1305` + `Argon2id` + `Ed25519` signatures with optional password, expiry, HWID lock, partial SNI/Auth locks, QR sharing, and Windows `.vc` file association.
- **Native AOT Flutter UI (`dart:ffi`)** — Borderless vertical NetMod-style desktop shell (`400×700`), electric purple dark/light themes, animated radar Ping button, live dual-line speed sparkline & session timer, streaming `sing-box` + handshake logs, Host Checker, Host to IP, IP Geo Lookup, Payload Generator & saved presets, Subscriptions, and Per-App Split Tunneling.
- **Windows-Only Wi-Fi Hotspot + Proxy Sharing** — Native Windows Mobile Hotspot control (zero UAC) with automatic LAN proxy binding (`0.0.0.0`), Wi-Fi QR code, and one-click Windows Firewall rule.
- **Notifications & Reliability** — System Tray, single-instance lock + live `.vc` open, auto-reconnect & network-change watchdog, proxy crash/reboot recovery, connection event notifications (Connected / Reconnecting / Disconnected), and permanent live data-usage notification while connected (Windows floating banner + Android foreground service).

## Building from Source

### Windows (Single-File All-in-One `dist/V2connect.exe`)
```powershell
.\scripts\fetch_wintun.ps1
.\scripts\build_core_windows.ps1
.\scripts\build_single_exe.ps1
```

### Android (`dist/V2connect.apk`)
Requires Android SDK + NDK (`scripts/build_android.ps1` compiles `arm64-v8a` & `armeabi-v7a` `libv2core.so` and builds the release APK):
```powershell
.\scripts\build_android.ps1
```

### Linux (`dist/V2connect-linux-x64.tar.gz`)
Run on a Linux host (or WSL2):
```bash
chmod +x ./scripts/build_linux.sh
./scripts/build_linux.sh
```

## Testing
```powershell
# Go core unit & E2E tests
cd core
go test -tags "with_gvisor,with_quic,with_wireguard,with_utls" ./...

# Flutter widget & live dart:ffi bridge tests
cd ..\app
flutter test
```
