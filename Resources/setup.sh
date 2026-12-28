#!/bin/bash
# Shared by the source installer, builds and tests. Never switch the system's developer directory.
select_kiri_toolchain() {
    local dir sdk compiler selected
    selected="${DEVELOPER_DIR:-$(/usr/bin/xcode-select -p 2>/dev/null || true)}"
    for dir in "$selected" /Applications/Xcode.app/Contents/Developer /Library/Developer/CommandLineTools; do
        [[ -d "$dir" ]] || continue
        sdk=$(DEVELOPER_DIR="$dir" /usr/bin/xcrun --sdk macosx --show-sdk-version 2>/dev/null) || continue
        [[ "$sdk" =~ ^[0-9]+\. && "${sdk%%.*}" -ge 26 ]] || continue
        compiler=$(DEVELOPER_DIR="$dir" /usr/bin/xcrun swiftc --version 2>/dev/null) || continue
        [[ "$compiler" =~ Swift[[:space:]]version[[:space:]]([0-9]+)\. ]] || continue
        [[ "${BASH_REMATCH[1]}" -ge 6 ]] || continue
        export DEVELOPER_DIR="$dir"
        KIRI_SDK="$sdk"
        return 0
    done
    return 1
}

# Compare the actual build inputs, including local edits and both bundled skills.
kiri_build_inputs() {
    local LC_ALL=C
    /usr/bin/shasum -a 256 build.sh Resources/{Info.plist,Icon.jpg,Icon.swift,local-signing.sh} \
        Resources/*.lproj/*.strings Sources/*.swift .agents/skills/{install-kiri,kiri-screenshot}/SKILL.md
}

# Installation can succeed while capture is waiting for a person. Keep the
# app's own status fields and describe capabilities separately.
kiri_receipt() {
    local status=$1 effect=$2 app=$3 cli=$4 screen enabled registered
    local capture=false shortcut=false attention=""
    screen=$(printf '%s' "$status" | plutil -extract screenCapture raw -expect bool -) || return 1
    enabled=$(printf '%s' "$status" | plutil -extract agentEnabled raw -expect bool -) || return 1
    registered=$(printf '%s' "$status" | plutil -extract shortcutRegistered raw -expect bool -) || return 1
    if [[ "$screen" == true && "$enabled" == true ]]; then capture=true; fi
    if [[ "$screen" == true && "$registered" == true ]]; then shortcut=true; fi
    if [[ "$screen" != true ]]; then attention='"screen_capture_permission",'; fi
    if [[ "$registered" != true ]]; then attention+='"shortcut_unavailable",'; fi
    if [[ "$enabled" != true ]]; then attention+='"agent_capture_disabled",'; fi
    printf '%s' "$status" |
        plutil -insert installation -string "$effect" -o - - |
        plutil -insert app -string "$app" -o - - |
        plutil -insert cli -string "$cli" -o - - |
        plutil -insert skills -json '["install-kiri","kiri-screenshot"]' -o - - |
        plutil -insert ready -json "{\"annotate\":true,\"agentCapture\":$capture,\"shortcut\":$shortcut}" -o - - |
        plutil -insert attention -json "[${attention%,}]" -o - - |
        plutil -insert recheck -string "./install.sh --verify" -o - -
    echo
}
