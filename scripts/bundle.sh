#!/bin/zsh
# Builds target/LitraGlow.app: the menu bar app plus its Control Center controls
# (a WidgetKit extension, controls/LitraControls.swift, used on macOS 26+).
# Usage: scripts/bundle.sh [--install]   (--install copies it to ~/Applications)
#
# Signs with your "Apple Development" identity if there is one (set SIGN_IDENTITY
# to choose another), else ad hoc. macOS may not load the controls from an
# ad hoc signed app.
set -euo pipefail
cd "${0:A:h}/.."

APP=target/LitraGlow.app
VERSION=$(cargo metadata --no-deps --format-version 1 | jq -r '.packages[0].version')
ARCH=$(uname -m)
IDENTITY=${SIGN_IDENTITY:-$(security find-identity -v -p codesigning \
  | awk -F'"' '/Apple Development/ { print $2; exit }')}
IDENTITY=${IDENTITY:--}

cargo build --release
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp target/release/litraglow "$APP/Contents/MacOS/LitraGlow"

# Icon: assets/icon.png (1024x1024, see scripts/make_icon.py) -> iconset -> icns.
tmp=$(mktemp -d)
set=$tmp/AppIcon.iconset; mkdir "$set"
for s in 16 32 128 256 512; do
  sips -z $s $s assets/icon.png --out "$set/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) assets/icon.png --out "$set/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$set" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$tmp"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Litra Glow</string>
  <key>CFBundleDisplayName</key><string>Litra Glow</string>
  <key>CFBundleIdentifier</key><string>com.osbyrne.litraglow</string>
  <key>CFBundleExecutable</key><string>LitraGlow</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

# Control Center extension, built the way Xcode would: the entry point must be
# _NSExtensionMain (Swift's own main crashes at launch), and the App Intents
# metadata must be extracted or the system can't run the controls' intents.
EXT=$APP/Contents/PlugIns/LitraControls.appex
OBJ=target/controls
rm -rf "$OBJ"; mkdir -p "$OBJ" "$EXT/Contents/MacOS" "$EXT/Contents/Resources"
SRC=$PWD/controls/LitraControls.swift
TOOLCHAIN=$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain
print -r -- '["AppIntent","AppEntity","AppEnum","EntityQuery","TransientEntity","DynamicOptionsProvider","AppShortcutsProvider","AppIntentsPackage","ControlConfigurationIntent","SetValueIntent","ControlWidget"]' \
  > "$OBJ/protocols.json"
xcrun swiftc -target "$ARCH-apple-macos26.0" -swift-version 6 -O -wmo -parse-as-library \
  -application-extension -module-name LitraControls "$SRC" -o "$EXT/Contents/MacOS/LitraControls" \
  -Xlinker -e -Xlinker _NSExtensionMain \
  -emit-const-values-path "$OBJ/LitraControls.swiftconstvalues" \
  -Xfrontend -const-gather-protocols-file -Xfrontend "$OBJ/protocols.json"
print -r -- "$SRC" > "$OBJ/sources.txt"
print -r -- "$PWD/$OBJ/LitraControls.swiftconstvalues" > "$OBJ/constvals.txt"
xcrun appintentsmetadataprocessor --force --deployment-aware-processing \
  --output "$EXT/Contents/Resources" --toolchain-dir "$TOOLCHAIN" --module-name LitraControls \
  --sdk-root "$(xcrun --show-sdk-path)" --xcode-version "$(xcodebuild -version | awk '/Build version/ { print $3 }')" \
  --platform-family macOS --deployment-target 26.0 --target-triple "$ARCH-apple-macos26.0" \
  --source-file-list "$OBJ/sources.txt" --swift-const-vals-list "$OBJ/constvals.txt" \
  --binary-file "$EXT/Contents/MacOS/LitraControls" 2>&1 | { rg -v ' appintentsmetadataprocessor\[' || true; }

cat > "$EXT/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>LitraControls</string>
  <key>CFBundleDisplayName</key><string>Litra Glow</string>
  <key>CFBundleIdentifier</key><string>com.osbyrne.litraglow.controls</string>
  <key>CFBundleExecutable</key><string>LitraControls</string>
  <key>CFBundlePackageType</key><string>XPC!</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleSupportedPlatforms</key><array><string>MacOSX</string></array>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSExtension</key><dict>
    <key>NSExtensionPointIdentifier</key><string>com.apple.widgetkit-extension</string>
  </dict>
</dict></plist>
PLIST

cat > "$OBJ/controls.entitlements" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>com.apple.security.app-sandbox</key><true/>
</dict></plist>
PLIST

# Inside out: the extension first, then the app that seals it.
codesign --force --sign "$IDENTITY" --entitlements "$OBJ/controls.entitlements" "$EXT"
codesign --force --sign "$IDENTITY" "$APP"
echo "Built $APP (signed: $IDENTITY)"

if [[ "${1:-}" == "--install" ]]; then
  mkdir -p ~/Applications
  rm -rf ~/Applications/LitraGlow.app
  cp -R "$APP" ~/Applications/
  echo "Installed to ~/Applications/LitraGlow.app"
fi
