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
