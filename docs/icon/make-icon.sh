#!/bin/bash
# Rebuilds resources/ChargeSurf.icns and docs/images/icon.png from generate-icon.swift.
# Needs only the Command Line Tools (swift, sips, iconutil).
set -euo pipefail
cd "$(dirname "$0")/../.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
swift docs/icon/generate-icon.swift "$T" >/dev/null
SET="$T/ChargeSurf.iconset"; mkdir -p "$SET"
for s in 16 32 128 256 512; do
  for n in 1 2; do
    px=$((s*n)); [ $n = 2 ] && x=@2x || x=
    [ $px -le 32 ] && from=small || from=icon      # 32 pixels and less have their own drawing
    sips -z $px $px "$T/$from-1024.png" --out "$SET/icon_${s}x${s}$x.png" >/dev/null
  done
done
iconutil -c icns "$SET" -o resources/ChargeSurf.icns
sips -z 256 256 "$T/icon-1024.png" --out docs/images/icon.png >/dev/null
echo "wrote resources/ChargeSurf.icns docs/images/icon.png"
