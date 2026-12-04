#!/usr/bin/env bash
# Builds V2connect natively on Linux x64 (libv2core.so + Flutter Linux release + .desktop + icon)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CORE_DIR="$ROOT/core"
APP_DIR="$ROOT/app"
OUT_LIB_DIR="$CORE_DIR/build/linux-x64"
DIST_DIR="$ROOT/dist"
TAGS="with_gvisor,with_quic,with_wireguard,with_utls"

echo "[1/3] Compiling libv2core.so (Linux x64)..."
mkdir -p "$OUT_LIB_DIR"
(
  cd "$CORE_DIR"
  CGO_ENABLED=1 GOOS=linux GOARCH=amd64 \
    go build -tags "$TAGS" -buildmode=c-shared -ldflags="-s -w" \
    -o "$OUT_LIB_DIR/libv2core.so" ./ffi
)

echo "[2/3] Building Flutter Linux Release..."
(
  cd "$APP_DIR"
  flutter build linux --release
)

echo "[3/3] Packaging Linux bundle + .desktop launcher..."
BUNDLE_DIR="$APP_DIR/build/linux/x64/release/bundle"
cp "$OUT_LIB_DIR/libv2core.so" "$BUNDLE_DIR/lib/libv2core.so"
cp "$APP_DIR/linux/v2connect.desktop" "$BUNDLE_DIR/v2connect.desktop"
cp "$APP_DIR/linux/v2connect.png" "$BUNDLE_DIR/v2connect.png"

mkdir -p "$DIST_DIR"
tar -C "$BUNDLE_DIR" -czf "$DIST_DIR/V2connect-linux-x64.tar.gz" .
echo "SUCCESS! Linux release bundle ready: $DIST_DIR/V2connect-linux-x64.tar.gz"
