#!/bin/bash
set -eu
cd "$(dirname "$0")"
label=io.github.magicismight.Kiri
app="$HOME/Applications/Kiri.app"
agent="$HOME/Library/LaunchAgents/$label.plist"
domain="gui/$(id -u)"
if [[ -e "$app" && "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" != "$label" ]]; then
    echo "Another application already exists at $app." >&2
    exit 1
fi
if [[ -e "$agent" && "$(plutil -extract Label raw "$agent")" != "$label" ]]; then
    echo "Another login agent already exists at $agent." >&2
    exit 1
fi
if [[ "${1:-}" != --built ]]; then ./build.sh; fi
codesign --verify --strict .build/Kiri.app
mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents"
if [[ -d "$app" ]]; then xcrun swift Resources/Stop.swift "$app"; fi
if launchctl print "$domain/$label" >/dev/null 2>&1; then
    launchctl bootout "$domain/$label"
fi
ditto .build/Kiri.app "$app"
codesign --verify --strict "$app"
plutil -create xml1 "$agent"
plutil -insert Label -string "$label" "$agent"
plutil -insert ProgramArguments -array "$agent"
plutil -insert ProgramArguments.0 -string "$app/Contents/MacOS/Kiri" "$agent"
plutil -insert ProgramArguments.1 -string "--login" "$agent"
plutil -insert RunAtLoad -bool true "$agent"
plutil -insert KeepAlive -dictionary "$agent"
plutil -insert KeepAlive.SuccessfulExit -bool false "$agent"
plutil -insert LimitLoadToSessionType -string Aqua "$agent"
plutil -lint "$agent"
launchctl bootstrap "$domain" "$agent"
