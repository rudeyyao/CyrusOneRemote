#!/bin/zsh
# Builds a universal (Apple Silicon + Intel) "Cyrus Remote.app" into ./build
#   ./build.sh            build only
#   ./build.sh --install  build, then copy to /Applications
#   ./build.sh --zip      build, then create ./dist/Cyrus-Remote-<version>.zip for a GitHub release
set -e
cd "$(dirname "$0")"

VERSION="1.0.1"
BUILD_NUMBER="2"
NAME="Cyrus Remote"
EXE="CyrusRemote"
APP="build/$NAME.app"

rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/obj
cp icon/AppIcon.icns "$APP/Contents/Resources/"   # drawn by icon/make-icon.swift

for ARCH in arm64 x86_64; do
  echo "Compiling $ARCH…"
  swiftc -O -parse-as-library -swift-version 5 -target "$ARCH-apple-macos14" \
    CyrusRemote.swift -o "build/obj/$EXE-$ARCH"
done
lipo -create "build/obj/$EXE-arm64" "build/obj/$EXE-x86_64" -output "$APP/Contents/MacOS/$EXE"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>io.github.cyrusremote</string>
  <key>CFBundleExecutable</key><string>$EXE</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>Not affiliated with Cyrus Audio Ltd. MIT License.</string>
  <key>NSBluetoothAlwaysUsageDescription</key><string>Cyrus Remote connects to your Cyrus amplifier over Bluetooth to control it.</string>
</dict></plist>
PLIST

# Ad-hoc signature (no Apple Developer ID). Required to run on Apple Silicon.
codesign --force --sign - "$APP"
rm -rf build/obj
echo "Built: $APP ($(lipo -archs "$APP/Contents/MacOS/$EXE"))"

case "$1" in
  --install)
    rm -rf "/Applications/$NAME.app"
    cp -R "$APP" /Applications/
    echo "Installed: /Applications/$NAME.app"
    ;;
  --zip)
    mkdir -p dist
    ZIP="dist/Cyrus-Remote-$VERSION.zip"
    rm -f "$ZIP"
    ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
    echo "Release zip: $ZIP"
    ;;
esac
