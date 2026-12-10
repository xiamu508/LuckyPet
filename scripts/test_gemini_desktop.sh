#!/bin/bash
# 使用隔离目录验证 Gemini 桌面版 account_config Protobuf 编解码、0600 快照防掉登与槽位切换（不触碰真实 Gemini 目录）。
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$PWD/inspection/gemini-desktop"
CACHE="$PWD/.cache/swift"
mkdir -p "$OUT" "$CACHE"
swiftc -swift-version 5 -module-cache-path "$CACHE" \
    src/Preferences.swift src/AntigravityAccountManager.swift src/GeminiDesktopAccountManager.swift tests/GeminiDesktopTests.swift \
    -framework Cocoa -o "$OUT/gemini-tests"
LUCKY_PET_CONFIG_DIR="$OUT/test-config" "$OUT/gemini-tests" "$OUT"
