#!/bin/bash
# 使用隔离配置目录验证 PetWindow 非激活面板、空间附着恢复、隐藏/显示与播放恢复行为。
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$PWD/inspection/pet-window-space"
CACHE="$PWD/.cache/swift"
mkdir -p "$OUT" "$CACHE"
export CLANG_MODULE_CACHE_PATH="$CACHE"
swiftc -swift-version 5 -module-cache-path "$CACHE" \
    src/Preferences.swift src/ClipLibrary.swift src/PetVideoView.swift \
    src/BubbleOverlay.swift src/GlassDesignSystem.swift src/PetWindow.swift \
    tests/PetWindowSpaceTests.swift \
    -framework Cocoa -framework AVFoundation \
    -o "$OUT/pet-window-space-tests"
CLIPS_DIR="${LUCKY_PET_RESOURCES:-/Applications/LuckyPet.app/Contents/Resources/clips}"
if [ -d "$PWD/Assets/clips" ]; then
    CLIPS_DIR="$PWD/Assets/clips"
fi
LUCKY_PET_CONFIG_DIR="$OUT/test-config" LUCKY_PET_RESOURCES="$CLIPS_DIR" "$OUT/pet-window-space-tests"
