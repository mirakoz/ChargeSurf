#!/bin/bash
# Regenerates the README images in docs/images.
# Renders the app's panels with fixed sample values (--preview ... --demo), then composes them.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -x build/ChargeSurf.app/Contents/MacOS/ChargeSurf ] || ./build.sh
APP=build/ChargeSurf.app/Contents/MacOS/ChargeSurf
SHOTS=$(mktemp -d)
trap 'rm -rf "${SHOTS:?}"' EXIT
LOC="-AppleLanguages (en) -AppleLocale en_US -display.temperatureUnit c"   # English text, decimal points, °C
# The menu bar as the README shows it, whatever this Mac's own choice: status word and percentage, with times.
LOC="$LOC -menubar.style text -menubar.icon 1 -menubar.percent 1 -menubar.timeOnBattery 1 -menubar.timeCharging 1"
LOC="$LOC -fan.speed 3500 -fan.minutes 30"      # not this Mac's own fan setting
for theme in light dark; do
  flag=""; [ "$theme" = dark ] && flag=--dark
  for demo in sailing charging heat battery; do
    "$APP" --preview "$SHOTS/main-$demo-$theme.png" --page main --demo "$demo" $flag $LOC &
    "$APP" --preview "$SHOTS/menubar-$demo-$theme.png" --page menubar --demo "$demo" $flag $LOC &
  done
  "$APP" --preview "$SHOTS/power-$theme.png" --page power --demo sailing $flag $LOC &
  "$APP" --preview "$SHOTS/devices-$theme.png" --page devices --demo sailing $flag $LOC &
  "$APP" --preview "$SHOTS/settings-$theme.png" --page settings --demo sailing $flag $LOC &
  "$APP" --preview "$SHOTS/onboarding-$theme.png" --page onboarding --demo sailing $flag $LOC &
  "$APP" --preview "$SHOTS/stats-$theme.png" --page stats --demo sailing $flag $LOC &
  "$APP" --preview "$SHOTS/temp-fan-$theme.png" --page temperature --demo sailing --fan-state manual $flag $LOC &
  "$APP" --preview "$SHOTS/temp-nofan-$theme.png" --page temperature --demo sailing --no-fan $flag $LOC &
  "$APP" --preview "$SHOTS/edit-$theme.png" --page main --demo sailing --edit $flag $LOC &
  wait
done
# The widget: its views compiled into a small preview app (an app bundle, for the English strings).
WP="$SHOTS/WidgetPreview.app/Contents"
mkdir -p "$WP/MacOS" "$WP/Resources"
cp -R resources/en.lproj "$WP/Resources/"
printf '<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>io.github.mirakoz.ChargeSurf.widget-preview</string><key>CFBundleExecutable</key><string>widget-preview</string><key>CFBundleDevelopmentRegion</key><string>en</string></dict></plist>' > "$WP/Info.plist"
sed 's/^@main$//' src/ChargeSurfWidget.swift > "$SHOTS/WidgetViews.swift"
swiftc -parse-as-library -target arm64-apple-macos15 "$SHOTS/WidgetViews.swift" src/Shared.swift docs/widget-preview.swift -o "$WP/MacOS/widget-preview"
"$WP/MacOS/widget-preview" "$SHOTS" $LOC
"$WP/MacOS/widget-preview" "$SHOTS" --dark $LOC
python3 docs/make_images.py "$SHOTS" docs/images
