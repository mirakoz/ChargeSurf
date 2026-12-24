#!/bin/bash
# Builds the daemon, the SMC probe tool and the menu bar app (with its widget) into ./build
# Requires Xcode Command Line Tools (clang, swiftc). Apple Silicon only.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
VERSION=0.7.0
BUILD=16

echo "== chargesurfd"
clang -O2 -Wall -Wextra -fno-objc-arc -framework Foundation -framework IOKit \
  src/smc.c src/fan.c src/chargesurfd.m -o build/chargesurfd

echo "== smc-probe"
clang -O2 -Wall -framework IOKit src/smc.c tools/smc-probe.c -o build/smc-probe

echo "== ChargeSurf.app"
APP=build/ChargeSurf.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
clang -O2 -Wall -target arm64-apple-macos15 -c src/smc.c -o build/smc.o      # the app only reads sensors with it
swiftc -O -parse-as-library -target arm64-apple-macos15 -import-objc-header src/smc.h \
  src/ChargeSurfApp.swift src/ChargeEstimate.swift src/ChargedPercent.swift src/ChargeLine.swift src/HistoryViews.swift src/Achievements.swift src/ThermalHistory.swift src/ThermalSensors.swift \
  src/ThermalPage.swift src/PanelLayout.swift src/PanelCards.swift src/Updates.swift src/Shared.swift build/smc.o -framework IOKit -o "$APP/Contents/MacOS/ChargeSurf"
cp -R resources/*.lproj "$APP/Contents/Resources/"
cp resources/ChargeSurf.icns "$APP/Contents/Resources/"   # rebuilt by docs/icon/make-icon.sh
# The background service and its installer, so the app can set it up, update it or remove it
# itself (with the admin password; Settings > Advanced). install.sh and uninstall.sh run
# unchanged from this folder, which has the same layout as the repository.
H="$APP/Contents/Resources/helper"
mkdir -p "$H/build" "$H/launchd"
cp build/chargesurfd "$H/build/"
cp install.sh uninstall.sh config.default "$H/"
cp launchd/io.github.mirakoz.chargesurf.plist "$H/launchd/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.mirakoz.ChargeSurf</string>
  <key>CFBundleName</key><string>ChargeSurf</string>
  <key>CFBundleDisplayName</key><string>ChargeSurf</string>
  <key>CFBundleExecutable</key><string>ChargeSurf</string>
  <key>CFBundleIconFile</key><string>ChargeSurf</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>tr</string><string>de</string><string>fr</string><string>es</string><string>pt-BR</string><string>ru</string><string>ja</string><string>ko</string><string>zh-Hans</string></array>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><true/>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLName</key><string>io.github.mirakoz.ChargeSurf</string>
    <key>CFBundleURLSchemes</key><array><string>chargesurf</string></array>
  </dict></array>
</dict></plist>
PLIST

echo "== ChargeSurfWidget.appex"
# The widget extension. It must be linked with the extension entry point (_NSExtensionMain),
# or it crashes at launch. Its build number carries the build time: macOS caches widget
# descriptors per version, so a new number makes it pick up changes.
EXT="$APP/Contents/PlugIns/ChargeSurfWidget.appex"
mkdir -p "$EXT/Contents/MacOS" "$EXT/Contents/Resources"
swiftc -O -parse-as-library -application-extension -target arm64-apple-macos15 \
  src/ChargeSurfWidget.swift src/Shared.swift \
  -Xlinker -e -Xlinker _NSExtensionMain -o "$EXT/Contents/MacOS/ChargeSurfWidget"
cp -R resources/*.lproj "$EXT/Contents/Resources/"
cat > "$EXT/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.mirakoz.ChargeSurf.Widget</string>
  <key>CFBundleName</key><string>ChargeSurfWidget</string>
  <key>CFBundleDisplayName</key><string>ChargeSurf</string>
  <key>CFBundleExecutable</key><string>ChargeSurfWidget</string>
  <key>CFBundlePackageType</key><string>XPC!</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD.$(date +%s)</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSExtension</key><dict>
    <key>NSExtensionPointIdentifier</key><string>com.apple.widgetkit-extension</string>
  </dict>
</dict></plist>
PLIST
# Ad-hoc sign. Folders synced by iCloud (e.g. ~/Documents) keep re-adding extended
# attributes that codesign rejects; install-app.sh signs again after copying out of them.
xattr -cr "$APP"
codesign --force -s - "$H/build/chargesurfd" 2>/dev/null &&
codesign --force -s - --entitlements resources/ChargeSurfWidget.entitlements "$EXT" 2>/dev/null &&
codesign --force -s - "$APP" 2>/dev/null || echo "note: could not sign in this folder (iCloud?); install-app.sh will sign the installed copy"
echo "built: build/chargesurfd build/smc-probe $APP"
