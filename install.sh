#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source Resources/setup.sh
label=io.github.magicismight.Kiri
app="$HOME/Applications/Kiri.app"
cli="$app/Contents/MacOS/Kiri"
agent="$HOME/Library/LaunchAgents/$label.plist"
domain="gui/$(id -u)"
mode=${1:-install}

fail() {
    printf '{"ok":false,"error":{"kind":"%s"}}' "$1" |
        /usr/bin/plutil -insert error.message -string "$2" -o - - >&2
    echo >&2
    exit 1
}

same_build() {
    [[ -f "$1/Contents/Resources/BuildInputs" ]] &&
        cmp -s Resources/Info.plist "$1/Contents/Info.plist" &&
        kiri_build_inputs | cmp -s - "$1/Contents/Resources/BuildInputs" &&
        codesign --verify --strict "$1" 2>/dev/null
}

check_paths() {
    if [[ -L "$app" || ( -e "$app" && "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist" 2>/dev/null)" != "$label" ) ]]; then
        fail app_conflict "Another application already exists at $app."
    fi
    if [[ -L "$agent" || ( -e "$agent" && "$(plutil -extract Label raw "$agent" 2>/dev/null)" != "$label" ) ]]; then
        fail agent_conflict "Another login agent already exists at $agent."
    fi
    local detail
    detail=$(/bin/bash Resources/links.sh check 2>&1) || fail link_conflict "$detail"
}

running() {
    launchctl print "$domain/$label" 2>/dev/null | grep 'state = running' >/dev/null
}

agent_matches() {
    [[ -f "$agent" && "$(plutil -extract ProgramArguments.0 raw "$agent" 2>/dev/null)" == "$cli" &&
        "$(plutil -extract ProcessType raw "$agent" 2>/dev/null)" == Interactive ]]
}

verify_installation() {
    local effect=$1 status attempt detail entry="$cli"
    same_build "$app" || fail install_mismatch "The signed app does not match this checkout. Run ./install.sh."
    detail=$(/bin/bash Resources/links.sh verify 2>&1) || fail links_missing "$detail"
    agent_matches || fail agent_missing "Run ./install.sh to register the login agent."
    if [[ -L "$HOME/.local/bin/kiri" && "$(readlink "$HOME/.local/bin/kiri")" == "$cli" ]]; then
        entry="$HOME/.local/bin/kiri"
    fi
    # bootstrap can return while the job is still in xpcproxy.
    for attempt in {1..40}; do
        if running; then break; fi
        sleep 0.25
    done
    running || fail agent_unavailable "Check the Kiri login item in this Mac's graphical session."
    status=$("$entry" status --json 2>/dev/null) || {
        printf '%s' '{"ok":false,"filesVerified":true,"error":{"kind":"service_unavailable","message":"Check local XPC access and rerun ./install.sh --verify."}}' |
            plutil -insert cli -string "$entry" -o - - >&2
        echo >&2
        exit 1
    }
    [[ "$(printf '%s' "$status" | plutil -extract build raw -)" == "$(plutil -extract CFBundleVersion raw Resources/Info.plist)" ]] ||
        fail build_mismatch "The running Kiri build differs from the signed app."
    kiri_receipt "$status" "$effect" "$app" "$entry"
}

case "$mode" in
    --help|-h)
        echo 'Usage: ./install.sh [--check | --verify | --built]'
        echo 'Check prerequisites without installing, verify an installation, or install an existing build.'
        echo 'With no arguments, test, build, sign, register and verify Kiri for this user.'
        exit 0 ;;
    --verify) verify_installation verified; exit 0 ;;
    --check|install|--built) ;;
    *) fail invalid_arguments "Run ./install.sh --help." ;;
esac
[[ ( "$(uname -m)" == arm64 || "$(sysctl -n hw.optional.arm64 2>/dev/null)" == 1 ) &&
   "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ]] ||
    fail unsupported_mac "Kiri requires an Apple silicon Mac running macOS 26 or newer."
check_paths
if [[ "$mode" != --built && -z "${KIRI_SIGN_IDENTITY:-}" ]] && same_build "$app" && agent_matches && running; then
    action=verify
    effect=reused
    if ! /bin/bash Resources/links.sh verify >/dev/null 2>&1; then
        action=repair
        effect=repaired
    fi
    if [[ "$mode" == --check ]]; then
        printf '{"ok":true,"action":"%s","buildRequired":false}\n' "$action"
    else
        if [[ "$action" == repair ]]; then /bin/bash Resources/links.sh install >&2; fi
        verify_installation "$effect"
    fi
    exit 0
fi

select_kiri_toolchain ||
    fail toolchain_required "Install or update Apple Command Line Tools or Xcode for Swift 6 and macOS SDK 26+. Retry ./install.sh."
effect=installed
if [[ -d "$app" ]]; then effect=updated; fi
if [[ "$mode" == --check ]]; then
    printf '{"ok":true,"buildRequired":true}' | plutil -insert sdk -string "$KIRI_SDK" -o - - |
        plutil -insert developerDir -string "$DEVELOPER_DIR" -o - -
    echo
    exit 0
fi
if [[ "$mode" != --built ]]; then
    ./test.sh >&2 || fail tests_failed "Tests failed. The installed app is unchanged."
    ./build.sh >&2 || fail build_failed "Build or signing failed. The installed app is unchanged."
fi
same_build .build/Kiri.app || fail build_mismatch "Rebuild the signed app from this checkout."
mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents"
if [[ -d "$app" ]]; then
    xcrun swift Resources/Stop.swift "$app" >&2 || fail app_busy "Finish any active capture and retry."
fi
if launchctl print "$domain/$label" >/dev/null 2>&1; then launchctl bootout "$domain/$label"; fi
ditto .build/Kiri.app "$app"
codesign --verify --strict "$app"
# Publish only a complete property list, even if setup is interrupted.
job=$(mktemp "$HOME/Library/LaunchAgents/.$label.XXXXXXXX")
trap 'if [[ -e "$job" ]]; then unlink "$job"; fi' EXIT
plutil -create xml1 "$job"
plutil -insert Label -string "$label" "$job"
plutil -insert ProgramArguments -json '[]' "$job"
plutil -insert ProgramArguments.0 -string "$cli" "$job"
plutil -insert ProgramArguments.1 -string "--login" "$job"
# The login agent owns the UI. A global hotkey has no XPC transaction to promote an Adaptive job.
plutil -insert ProcessType -string Interactive "$job"
plutil -insert MachServices -xml '<dict><key>io.github.magicismight.Kiri.capture</key><true/></dict>' "$job"
plutil -insert RunAtLoad -bool true "$job"
plutil -insert KeepAlive -dictionary "$job"
plutil -insert KeepAlive.SuccessfulExit -bool false "$job"
plutil -insert LimitLoadToSessionType -string Aqua "$job"
plutil -lint "$job" >&2
mv "$job" "$agent"
trap - EXIT
launchctl bootstrap "$domain" "$agent" || fail agent_unavailable "Kiri was copied. Check login items and rerun ./install.sh."
/bin/bash Resources/links.sh install >&2
xcrun swift Resources/Register.swift "$app" >&2 || fail registration_failed "Open Kiri in Applications to register edit links."
verify_installation "$effect"
