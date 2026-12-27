#!/bin/bash
set -eu
cd "$(dirname "$0")"
label=io.github.magicismight.Kiri
app="$HOME/Applications/Kiri.app"
agent="$HOME/Library/LaunchAgents/$label.plist"
domain="gui/$(id -u)"
verify_installation() {
    codesign --verify --strict "$app"
    for key in CFBundleIdentifier CFBundleShortVersionString CFBundleVersion; do
        if [[ "$(plutil -extract "$key" raw Resources/Info.plist)" != "$(plutil -extract "$key" raw "$app/Contents/Info.plist")" ]]; then
            echo "Installed $key does not match this checkout." >&2
            exit 1
        fi
    done
    /bin/bash Resources/links.sh verify
    # bootstrap can return while the job is still in xpcproxy.
    for attempt in {1..40}; do
        if launchctl print "$domain/$label" 2>/dev/null | grep -q 'state = running'; then
            "$app/Contents/MacOS/Kiri" status
            return
        fi
        sleep 0.25
    done
    echo "The Kiri login agent did not start. Check launchctl print $domain/$label." >&2
    exit 1
}

case "${1:-}" in
    --verify) verify_installation; exit 0 ;;
    ""|--built) ;;
    *) echo "Usage: ./install.sh [--built|--verify]" >&2; exit 2 ;;
esac

if [[ -e "$app" && "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" != "$label" ]]; then
    echo "Another application already exists at $app." >&2
    exit 1
fi
if [[ -e "$agent" && "$(plutil -extract Label raw "$agent")" != "$label" ]]; then
    echo "Another login agent already exists at $agent." >&2
    exit 1
fi
/bin/bash Resources/links.sh check
if [[ "${1:-}" != --built ]]; then ./build.sh; fi
codesign --verify --strict .build/Kiri.app
for skill in install-kiri kiri-screenshot; do
    cmp ".agents/skills/$skill/SKILL.md" ".build/Kiri.app/Contents/Resources/Skills/$skill/SKILL.md"
done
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
plutil -insert MachServices -xml '<dict><key>io.github.magicismight.Kiri.capture</key><true/></dict>' "$agent"
plutil -insert RunAtLoad -bool true "$agent"
plutil -insert KeepAlive -dictionary "$agent"
plutil -insert KeepAlive.SuccessfulExit -bool false "$agent"
plutil -insert LimitLoadToSessionType -string Aqua "$agent"
plutil -lint "$agent"
launchctl bootstrap "$domain" "$agent"
/bin/bash Resources/links.sh install
verify_installation
