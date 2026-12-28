#!/bin/bash
set -eu
cd "$(dirname "$0")"
source Resources/setup.sh
select_kiri_toolchain || { echo "Kiri needs Swift 6 and the macOS 26 SDK or newer." >&2; exit 1; }
app=.build/Kiri.app/Contents
mkdir -p "$app/MacOS" "$app/Resources" .build/Kiri.iconset
if [[ ! -f "$app/Resources/Kiri.icns" || Resources/Icon.jpg -nt "$app/Resources/Kiri.icns" || Resources/Icon.swift -nt "$app/Resources/Kiri.icns" ]]; then
    xcrun swift Resources/Icon.swift
    iconutil -c icns .build/Kiri.iconset -o "$app/Resources/Kiri.icns"
fi
cp Resources/Info.plist "$app/"
cp -R Resources/*.lproj "$app/Resources/"
kiri_build_inputs > "$app/Resources/BuildInputs"
for skill in install-kiri kiri-screenshot; do
    mkdir -p "$app/Resources/Skills/$skill"
    cp ".agents/skills/$skill/SKILL.md" "$app/Resources/Skills/$skill/"
done
xcrun swiftc -module-cache-path .build/modules -swift-version 6 -O -whole-module-optimization -target arm64-apple-macos26.0 Sources/*.swift -o "$app/MacOS/Kiri"
if [[ -n "${KIRI_SIGN_IDENTITY:-}" ]]; then
    codesign --force --sign "$KIRI_SIGN_IDENTITY" .build/Kiri.app
else
    ./Resources/local-signing.sh
fi
codesign --verify --strict .build/Kiri.app
