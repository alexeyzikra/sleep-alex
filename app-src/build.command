#!/bin/zsh

set -e

cd "$(dirname "$0")/.." || exit 1
ROOT="$PWD"
APP="$ROOT/Контроль сна.app"
APP_SRC="$ROOT/app-src"
SWIFTC="/usr/bin/swiftc"

if [ ! -x "$SWIFTC" ]; then
  echo "Не найден компилятор Swift. Он входит в Command Line Tools для macOS."
  exit 1
fi

case "$(uname -m)" in
  arm64) TARGET="arm64-apple-macos13.0" ;;
  x86_64) TARGET="x86_64-apple-macos13.0" ;;
  *) echo "Неизвестная архитектура: $(uname -m)"; exit 1 ;;
esac

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
BUILD_TMP="$APP_SRC/.build"
rm -rf "$BUILD_TMP"
mkdir -p "$BUILD_TMP/module-cache"
export CLANG_MODULE_CACHE_PATH="$BUILD_TMP/module-cache"

"$SWIFTC" -O -swift-version 5 -target "$TARGET" -framework AppKit \
  -module-cache-path "$BUILD_TMP/module-cache" \
  -o "$APP/Contents/MacOS/sleep-alex" "$APP_SRC/main.swift"

ICONSET="$BUILD_TMP/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z $size $size public/icon-512.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) public/icon-512.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>ru</string>
  <key>CFBundleDisplayName</key><string>Контроль сна</string>
  <key>CFBundleExecutable</key><string>sleep-alex</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIdentifier</key><string>local.sleep-alex.diary</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>Контроль сна</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSMultipleInstancesProhibited</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>ProjectPath</key><string>$ROOT</string>
</dict>
</plist>
PLIST

printf 'APPL????' > "$APP/Contents/PkgInfo"

/usr/bin/codesign --force --sign - "$APP" >/dev/null 2>&1
/usr/bin/codesign --verify --deep --strict "$APP"

rm -rf "$BUILD_TMP"

echo "Готово: $APP"
