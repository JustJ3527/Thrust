#!/bin/bash
# Construit dist/Thrust.app. Avec --install, la copie dans /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product Thrust
swift build -c release --product thrust-fan
BIN="$(swift build -c release --show-bin-path)"
APP=dist/Thrust.app
rm -rf dist/Thrust.app dist/Thrust.iconset
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Thrust" "$APP/Contents/MacOS/Thrust"
cp "$BIN/thrust-fan" "$APP/Contents/MacOS/thrust-fan"
cp scripts/Info.plist "$APP/Contents/Info.plist"
cp -R web "$APP/Contents/Resources/web"
swift scripts/icon.swift dist/Thrust.iconset
iconutil -c icns dist/Thrust.iconset -o "$APP/Contents/Resources/Thrust.icns"
rm -rf dist/Thrust.iconset
# Signature locale : suffisante sur votre Mac, pas pour distribuer l'app.
codesign --force --sign - "$APP/Contents/MacOS/thrust-fan"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
echo "Construit : $APP"

if [[ "${1:-}" == "--install" ]]; then
    pkill -x Thrust || true
    rm -rf /Applications/Thrust.app
    cp -R "$APP" /Applications/Thrust.app
    echo "Installé : /Applications/Thrust.app"
fi
