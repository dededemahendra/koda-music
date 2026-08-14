#!/bin/bash
# Build Koda Music.app with Command Line Tools only — no Xcode, no xcodebuild.
#
# Order matters: compile, icon, assemble, sign. Ad-hoc signatures cover Contents/
# wholesale, so editing anything inside the bundle after signing invalidates it.
# Signing is always last.
set -euo pipefail

APP_NAME="Koda Music"
EXEC_NAME="Koda"
BUNDLE_ID="co.sistercreatives.koda"
VERSION="0.1.0"
BUILD_NUM="1"
MIN_MACOS="14.0"
CONFIG="${1:-debug}"
ICON_SRC="${ICON_SRC:-}"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$ROOT/build"
APP="$BUILD_DIR/$APP_NAME.app"

echo "==> swift build -c $CONFIG"
cd "$ROOT"
swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)/$EXEC_NAME"
[ -x "$BIN" ] || { echo "no binary at $BIN" >&2; exit 1; }

mkdir -p "$BUILD_DIR"

ICNS=""
if [ -n "$ICON_SRC" ] && [ -f "$ICON_SRC" ]; then
  echo "==> AppIcon.icns from $ICON_SRC"
  ICONSET="$BUILD_DIR/AppIcon.iconset"
  rm -rf "$ICONSET"; mkdir -p "$ICONSET"
  for s in 16 32 128 256 512; do
    sips -z $s $s             "$ICON_SRC" --out "$ICONSET/icon_${s}x${s}.png"    >/dev/null
    sips -z $((s*2)) $((s*2)) "$ICON_SRC" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  ICNS="$BUILD_DIR/AppIcon.icns"
  iconutil -c icns "$ICONSET" -o "$ICNS"
fi

echo "==> assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$EXEC_NAME"
printf 'APPL????' > "$APP/Contents/PkgInfo"
[ -n "$ICNS" ] && cp "$ICNS" "$APP/Contents/Resources/AppIcon.icns"

# CFBundleName is the string the system Now Playing UI shows as the source app.
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key>                   <string>$APP_NAME</string>
	<key>CFBundleDisplayName</key>            <string>$APP_NAME</string>
	<key>CFBundleExecutable</key>             <string>$EXEC_NAME</string>
	<key>CFBundleIdentifier</key>             <string>$BUNDLE_ID</string>
	<key>CFBundlePackageType</key>            <string>APPL</string>
	<key>CFBundleInfoDictionaryVersion</key>  <string>6.0</string>
	<key>CFBundleShortVersionString</key>     <string>$VERSION</string>
	<key>CFBundleVersion</key>                <string>$BUILD_NUM</string>
	<key>CFBundleIconFile</key>               <string>AppIcon</string>
	<key>LSMinimumSystemVersion</key>         <string>$MIN_MACOS</string>
	<key>NSPrincipalClass</key>               <string>NSApplication</string>
	<key>NSHighResolutionCapable</key>        <true/>
	<key>NSSupportsAutomaticGraphicsSwitching</key> <true/>
	<key>LSApplicationCategoryType</key>      <string>public.app-category.music</string>
</dict>
</plist>
PLIST

plutil -lint "$APP/Contents/Info.plist" >/dev/null

echo "==> codesign (ad-hoc, last step)"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict "$APP"

echo "==> built $APP"
