#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_NAME="NetworkSentinel"
APP_DIR="$DIST_DIR/$APP_NAME.app"
ICONSET_DIR="$DIST_DIR/$APP_NAME.iconset"
ICON_PNG="$DIST_DIR/$APP_NAME-1024.png"
ICON_ICNS="$DIST_DIR/$APP_NAME.icns"
BIN_RELEASE="$ROOT_DIR/.build/release/sentinel"
GUI_BIN_RELEASE="$ROOT_DIR/.build/release/NetworkSentinelGUI"
VERSION="0.1.0"

mkdir -p "$DIST_DIR"

cd "$ROOT_DIR"
swift build -c release --product sentinel
swift build -c release --product NetworkSentinelGUI

swift "$ROOT_DIR/packaging/make_icon.swift" "$ICON_PNG"

rm -rf "$ICONSET_DIR" "$ICON_ICNS"
mkdir -p "$ICONSET_DIR"

sips -z 16 16     "$ICON_PNG" --out "$ICONSET_DIR/icon_16x16.png" >/dev/null
sips -z 32 32     "$ICON_PNG" --out "$ICONSET_DIR/icon_16x16@2x.png" >/dev/null
sips -z 32 32     "$ICON_PNG" --out "$ICONSET_DIR/icon_32x32.png" >/dev/null
sips -z 64 64     "$ICON_PNG" --out "$ICONSET_DIR/icon_32x32@2x.png" >/dev/null
sips -z 128 128   "$ICON_PNG" --out "$ICONSET_DIR/icon_128x128.png" >/dev/null
sips -z 256 256   "$ICON_PNG" --out "$ICONSET_DIR/icon_128x128@2x.png" >/dev/null
sips -z 256 256   "$ICON_PNG" --out "$ICONSET_DIR/icon_256x256.png" >/dev/null
sips -z 512 512   "$ICON_PNG" --out "$ICONSET_DIR/icon_256x256@2x.png" >/dev/null
sips -z 512 512   "$ICON_PNG" --out "$ICONSET_DIR/icon_512x512.png" >/dev/null
cp "$ICON_PNG" "$ICONSET_DIR/icon_512x512@2x.png"
iconutil -c icns "$ICONSET_DIR" -o "$ICON_ICNS"

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BIN_RELEASE" "$APP_DIR/Contents/MacOS/sentinel"
cp "$GUI_BIN_RELEASE" "$APP_DIR/Contents/MacOS/$APP_NAME"
chmod +x "$APP_DIR/Contents/MacOS/$APP_NAME" "$APP_DIR/Contents/MacOS/sentinel"

cp "$ICON_ICNS" "$APP_DIR/Contents/Resources/AppIcon.icns"

cat > "$APP_DIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key>
  <string>$APP_NAME</string>
  <key>CFBundleDisplayName</key>
  <string>$APP_NAME</string>
  <key>CFBundleExecutable</key>
  <string>$APP_NAME</string>
  <key>CFBundleIdentifier</key>
  <string>com.antonesse.networksentinel</string>
  <key>CFBundleVersion</key>
  <string>$VERSION</string>
  <key>CFBundleShortVersionString</key>
  <string>$VERSION</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
</dict>
</plist>
PLIST

cat > "$DIST_DIR/README.release.txt" <<TXT
NetworkSentinel release artifacts

1) CLI binary:
   $DIST_DIR/sentinel

2) GUI App bundle:
   $APP_DIR

3) Installer pkg:
   $DIST_DIR/NetworkSentinel.pkg

4) Zip archive:
   $DIST_DIR/NetworkSentinel.app.zip

The package is unsigned. For trusted distribution, sign with Developer ID and notarize.
TXT

cp "$BIN_RELEASE" "$DIST_DIR/sentinel"
chmod +x "$DIST_DIR/sentinel"

rm -f "$DIST_DIR/NetworkSentinel.app.zip"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$DIST_DIR/NetworkSentinel.app.zip"

rm -rf "$DIST_DIR/pkgroot"
mkdir -p "$DIST_DIR/pkgroot/usr/local/bin"
cp "$DIST_DIR/sentinel" "$DIST_DIR/pkgroot/usr/local/bin/sentinel"

rm -f "$DIST_DIR/NetworkSentinel.pkg"
pkgbuild \
  --root "$DIST_DIR/pkgroot" \
  --identifier "com.antonesse.networksentinel" \
  --version "$VERSION" \
  --install-location "/" \
  "$DIST_DIR/NetworkSentinel.pkg" >/dev/null

echo "Release build complete:"
echo "  $DIST_DIR/sentinel"
echo "  $APP_DIR"
echo "  $DIST_DIR/NetworkSentinel.app.zip"
echo "  $DIST_DIR/NetworkSentinel.pkg"
