#!/bin/bash
# 构建 LuckyPet.app（原生 macOS 桌宠 + 久坐提醒）
set -euo pipefail
cd "$(dirname "$0")"

APP="dist/LuckyPet.app"
BIN="LuckyPet"
SRC="src"
CACHE="$PWD/.cache/swift"
mkdir -p "$CACHE"
export CLANG_MODULE_CACHE_PATH="$CACHE"

CLIPS_DIR="${LUCKY_PET_CLIPS_DIR:-Assets/clips}"
if [ ! -d "$CLIPS_DIR" ] || ! find "$CLIPS_DIR" -type f -name '*.mov' -print -quit | grep -q .; then
    echo "缺少动画素材目录 $CLIPS_DIR/*.mov，请先准备 1280×720 的 HEVC with Alpha 动画素材（或设置 LUCKY_PET_CLIPS_DIR）。" >&2
    exit 1
fi

echo "== 1/5 编译 =="
swiftc -swift-version 5 -O -module-cache-path "$CACHE" -o "$BIN" "$SRC"/*.swift \
    -framework Cocoa -framework AVFoundation \
    -framework UserNotifications -framework ServiceManagement -framework IOKit \
    -framework CoreBluetooth -framework IOBluetooth -framework GameController

echo "== 2/5 准备图标 =="
if [ ! -f icon_work/AppIcon.icns ]; then
    if [ ! -f icon_work/icon_1024.png ]; then
        echo "缺少 icon_work/AppIcon.icns 或 icon_work/icon_1024.png。" >&2
        exit 1
    fi
    ICONSET="icon_work/LuckyPet.iconset"
    mkdir -p "$ICONSET"
    for spec in "16 16x16" "32 16x16@2x" "32 32x32" "64 32x32@2x" \
                "128 128x128" "256 128x128@2x" "256 256x256" \
                "512 256x256@2x" "512 512x512" "1024 512x512@2x"; do
        size="${spec%% *}"; name="${spec##* }"
        sips -z "$size" "$size" icon_work/icon_1024.png --out "$ICONSET/icon_$name.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o icon_work/AppIcon.icns
fi

echo "== 3/5 组装 .app =="
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/LuckyPet"
cp Info.plist "$APP/Contents/Info.plist"
cp icon_work/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"
cp NOTICE.md LICENSE "$APP/Contents/Resources/"
if [ -f Assets/hd_manifest.json ]; then
    cp Assets/hd_manifest.json "$APP/Contents/Resources/hd_manifest.json"
fi

echo "== 4/5 复制动画素材 =="
rsync -a "$CLIPS_DIR/" "$APP/Contents/Resources/clips/"

echo "== 5/5 ad-hoc 签名 =="
codesign --force --deep --sign - "$APP" 2>&1 | tail -2

du -sh "$APP"
echo "产物: $(pwd)/$APP"
