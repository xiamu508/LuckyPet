#!/bin/bash
# 使用 Mock CLI 与隔离目录验证 Antigravity 凭证保留、防掉登与快捷切号逻辑（不触碰真实账号库）。
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$PWD/inspection/antigravity-accounts"
CACHE="$PWD/.cache/swift"
mkdir -p "$OUT" "$CACHE"
swiftc -swift-version 5 -module-cache-path "$CACHE" \
    src/Preferences.swift src/AntigravityAccountManager.swift tests/AntigravityAccountTests.swift \
    -framework Cocoa -o "$OUT/antigravity-tests"
LUCKY_PET_CONFIG_DIR="$OUT/test-config" "$OUT/antigravity-tests" "$OUT"
