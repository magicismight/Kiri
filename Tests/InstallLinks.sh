#!/bin/bash
set -eu
cd "$(dirname "$0")/.."

# Exercise registration in disposable home directories, without launching the app.
tmp=$(mktemp -d "${TMPDIR:-/tmp}/kiri-links.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/Mac User"
unset CLAUDE_CONFIG_DIR
app="$HOME/Applications/Kiri.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
cp -R .agents/skills "$app/Resources/Skills"
touch "$app/MacOS/Kiri"
links() { /bin/bash Resources/links.sh "$1"; }
links check
links install
links verify
links install
links verify

dir="$HOME/.agents/skills/kiri-screenshot"
unlink "$dir"
bundled="/Applications/Kiri.app/Contents/Resources/Skills/kiri-screenshot"
ln -s "$bundled" "$dir"
links check
[[ "$(readlink "$dir")" == "$bundled" ]]
if links verify 2>/dev/null; then exit 1; fi
links install
links verify
[[ "$(readlink "$dir")" == "$app/Resources/Skills/kiri-screenshot" ]]
unlink "$dir"
ln -s "$HOME/custom" "$dir"
if links install 2>/dev/null; then exit 1; fi
[[ "$(readlink "$dir")" == "$HOME/custom" ]]
unlink "$dir"
links install

for name in install-kiri kiri-screenshot; do
    for root in .agents .claude; do
        dir="$HOME/$root/skills/$name"
        [[ -L "$dir" && -f "$dir/SKILL.md" && ! -L "$dir/SKILL.md" ]]
    done
    # Recreate the old managed layout.
    dir="$HOME/.agents/skills/$name"
    unlink "$dir"
    mkdir "$dir"
    ln -s "$app/Resources/Skills/$name/SKILL.md" "$dir/SKILL.md"
done
if links verify 2>/dev/null; then exit 1; fi
links check
links install
links verify

export CLAUDE_CONFIG_DIR="$HOME/Claude profile"
links install
links verify
[[ -L "$CLAUDE_CONFIG_DIR/skills/kiri-screenshot" ]]

dir="$HOME/.agents/skills/install-kiri"
unlink "$dir"
mkdir "$dir"
ln -s "$app/Resources/Skills/install-kiri/SKILL.md" "$dir/SKILL.md"
touch "$dir/.custom"
if links check 2>/dev/null; then exit 1; fi
if links install 2>/dev/null; then exit 1; fi
[[ -e "$dir/.custom" && -L "$dir/SKILL.md" ]]
unlink "$dir/SKILL.md"
echo "User skill" > "$dir/SKILL.md"
if links install 2>/dev/null; then exit 1; fi
[[ "$(cat "$dir/SKILL.md")" == "User skill" ]]

echo "Passed skill registration, repeat installation, migration and conflict preservation"

# A successful install can still have an unavailable capability.
source Resources/setup.sh
check_ready() {
    local status receipt
    status="{\"ok\":true,\"screenCapture\":$1,\"agentEnabled\":$2,\"shortcutRegistered\":$3}"
    receipt=$(kiri_receipt "$status" installed "$app" "$app/MacOS/Kiri")
    [[ "$(printf '%s' "$receipt" | plutil -extract ready.annotate raw -)" == true ]]
    [[ "$(printf '%s' "$receipt" | plutil -extract ready.agentCapture raw -)" == "$4" ]]
    [[ "$(printf '%s' "$receipt" | plutil -extract ready.shortcut raw -)" == "$5" ]]
    [[ "$(printf '%s' "$receipt" | plutil -extract attention raw -)" == "$6" ]]
    [[ "$(printf '%s' "$receipt" | plutil -extract cli raw -)" == "$app/MacOS/Kiri" ]]
}
check_ready true  true  true  true  true  0
check_ready false true  true  false false 1
check_ready true  false true  false true  1
check_ready true  true  false true  false 1
check_ready false false false false false 3
echo "Passed installation receipts for missing permission, disabled agents and shortcut conflicts"
