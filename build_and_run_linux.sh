#!/usr/bin/env bash
# GooseForge 1-Click Installer, Builder & GUI Launcher for Linux (x64)
# Cara pakai: chmod +x build_and_run_linux.sh && ./build_and_run_linux.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

GOOSE_VER="v2026.6"
BIN_DIR="$SCRIPT_DIR/.goose_bin"
GOOSE_BIN="$(command -v goose || true)"

if [ -z "$GOOSE_BIN" ]; then
    LOCAL_BIN="$BIN_DIR/goose-${GOOSE_VER}-linux-x64/goose"
    if [ ! -x "$LOCAL_BIN" ]; then
        echo "[GooseForge] Mengunduh compiler resmi Goose ${GOOSE_VER} (Linux x64)..."
        mkdir -p "$BIN_DIR"
        URL="https://github.com/aardappel/goose/releases/download/${GOOSE_VER}/goose-${GOOSE_VER}-linux-x64.tar.gz"
        curl -fL "$URL" -o "$BIN_DIR/goose.tar.gz"
        tar -xzf "$BIN_DIR/goose.tar.gz" -C "$BIN_DIR"
        rm -f "$BIN_DIR/goose.tar.gz"
    fi
    GOOSE_BIN="$LOCAL_BIN"
fi

echo "[GooseForge] Compiler Goose siap: $GOOSE_BIN"

if [ ! -x "$SCRIPT_DIR/gooseforge" ]; then
    echo "[GooseForge] Mem-build binary native gooseforge (CLI + SDL3/Nuklear GUI)..."
    "$GOOSE_BIN" build "$SCRIPT_DIR/gooseforge.goose"
fi

echo "[GooseForge] Membuka GooseForge Native Desktop Studio GUI..."
exec "$SCRIPT_DIR/gooseforge" gui
