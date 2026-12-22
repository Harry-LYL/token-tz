#!/bin/bash
# 一键构建 TZSync.app 与 DMG（无 Xcode 工程）
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
cd "$HERE/TZSync"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/tzsync-build.XXXXXXXX")"
trap 'rm -rf "$WORK"' EXIT

APP="$HERE/build/TZSync.app"
DMG_DIR="$HERE/dmg"
DMG_OUT="${1:-$HOME/Desktop/TZSync-1.10.1-universal.dmg}"
ARCH="${2:-universal}"   # arm64 | x86_64 | universal

echo "==> 编译（arm64 + x86_64 → universal）"
build_arch() {
  local arch="$1"
  clang -c helper.c -o "$WORK/tzsync_helper_$arch.o" \
    -target "$arch-apple-macos13.0" -Wno-deprecated-declarations
  swiftc -O -swift-version 5 -target "$arch-apple-macos13.0" \
    -Xcc -Wno-deprecated-declarations \
    -import-objc-header bridging.h Sources/*.swift "$WORK/tzsync_helper_$arch.o" \
    -o "$WORK/tzsync_bin_$arch" \
    -framework Cocoa -framework SwiftUI -framework Security -framework SystemConfiguration -framework UserNotifications
  swiftc -O -swift-version 5 -target "$arch-apple-macos13.0" \
    Sources/UsageSnapshot.swift Sources/ClockCard.swift "$HERE"/TZSyncMenu/*.swift -o "$WORK/tzsync_menu_$arch" \
    -framework Cocoa
}
case "$ARCH" in
  arm64|x86_64)
    build_arch "$ARCH"
    cp "$WORK/tzsync_bin_$ARCH" "$WORK/tzsync_bin"
    cp "$WORK/tzsync_menu_$ARCH" "$WORK/tzsync_menu_bin"
    ;;
  universal)
    build_arch arm64
    build_arch x86_64
    lipo -create -output "$WORK/tzsync_bin" "$WORK/tzsync_bin_arm64" "$WORK/tzsync_bin_x86_64"
    lipo -create -output "$WORK/tzsync_menu_bin" "$WORK/tzsync_menu_arm64" "$WORK/tzsync_menu_x86_64"
    ;;
  *) echo "未知架构: $ARCH"; exit 2 ;;
esac
lipo -info "$WORK/tzsync_bin"

cd "$HERE"
echo "==> 组装 .app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$WORK/tzsync_bin" "$APP/Contents/MacOS/TZSync"
cp Resources/TZSync.icns "$APP/Contents/Resources/TZSync.icns"

MENU_APP="$APP/Contents/Resources/TZSyncMenu.app"
mkdir -p "$MENU_APP/Contents/MacOS"
cp "$WORK/tzsync_menu_bin" "$MENU_APP/Contents/MacOS/TZSyncMenu"
cat > "$MENU_APP/Contents/Info.plist" <<'MENU_PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>TZSyncMenu</string>
  <key>CFBundleDisplayName</key><string>TZSync Menu</string>
  <key>CFBundleIdentifier</key><string>com.harry.tzsync.menu</string>
  <key>CFBundleExecutable</key><string>TZSyncMenu</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.10.1</string>
  <key>CFBundleVersion</key><string>18</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
MENU_PLIST
codesign --force --sign - "$MENU_APP"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>TZSync</string>
  <key>CFBundleDisplayName</key><string>TZSync</string>
  <key>CFBundleIdentifier</key><string>com.harry.tzsync</string>
  <key>CFBundleExecutable</key><string>TZSync</string>
  <key>CFBundleIconFile</key><string>TZSync</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.10.1</string>
  <key>CFBundleVersion</key><string>18</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHumanReadableCopyright</key><string>TZSync</string>
</dict>
</plist>
PLIST

echo "==> 签名"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"

echo "==> 打包 DMG"
rm -rf "$DMG_DIR" && mkdir -p "$DMG_DIR"
cp -R "$APP" "$DMG_DIR/"
ln -s /Applications "$DMG_DIR/Applications"

case "$ARCH" in
  arm64)  ARCH_NOTE="arm64（Apple Silicon：M1/M2/M3/M4 系列）";  WRONG="Intel Mac" ;;
  x86_64) ARCH_NOTE="x86_64（Intel Mac）";                       WRONG="Apple Silicon（会走 Rosetta 转译，建议换 arm64 包）" ;;
  *)      ARCH_NOTE="universal（arm64 + x86_64，两种机器都能跑）"; WRONG="无" ;;
esac

{
  echo "TZSync 1.10.1"
  echo "================"
  echo
  echo "本包架构：$ARCH_NOTE"
  echo "适用：macOS 13.0 及以上；需要管理员账户（首次启动要输一次密码）"
  echo "不适用：$WRONG"
  echo
  echo "不确定自己的机器是哪种？打开「终端」执行：uname -m"
  echo "  arm64  -> 需要 Apple Silicon 包"
  echo "  x86_64 -> 需要 Intel 包"
  echo
  echo "----------------------------------------"
  echo
  sed -n '3,$p' Installer/安装说明.txt
} > "$DMG_DIR/安装说明.txt"
rm -f "$DMG_OUT"
case "$ARCH" in
  arm64)   VOLNAME="TZSync 1.10.1 (Apple Silicon)" ;;
  x86_64)  VOLNAME="TZSync 1.10.1 (Intel)" ;;
  *)       VOLNAME="TZSync 1.10.1 (Universal)" ;;
esac
hdiutil create -volname "$VOLNAME" -srcfolder "$DMG_DIR" -ov -format UDZO -fs HFS+ "$DMG_OUT" >/dev/null
echo "==> 完成: $DMG_OUT"
ls -lh "$DMG_OUT"