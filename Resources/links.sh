#!/bin/bash
set -eu

# Both clients scan linked skill directories. Codex can skip a linked SKILL.md.
mode=$1
case "$mode" in check|install|verify) ;; *) exit 2 ;; esac
app="$HOME/Applications/Kiri.app"
claude_home="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"

register_entry() {
    local source=$1 destination=$2 app_link=${3:-}
    if [[ -L "$destination" && "$(readlink "$destination")" == "$source" ]]; then
        if [[ "$mode" == verify && ! -e "$destination" ]]; then
            echo "Broken link at $destination" >&2
            exit 1
        fi
        return
    fi

    # Switch a bundled skill to the agent installation without touching unrelated links.
    if [[ -n "$app_link" && -L "$destination" && "$(readlink "$destination")" == "$app_link" ]]; then
        if [[ "$mode" == install ]]; then unlink "$destination"; fi
    elif [[ ! -L "$destination" && -d "$destination" &&
          -L "$destination/SKILL.md" && "$(readlink "$destination/SKILL.md")" == "$source/SKILL.md" &&
          -z "$(find "$destination" -mindepth 1 -maxdepth 1 ! -name SKILL.md -print -quit)" ]]; then
        if [[ "$mode" == install ]]; then
            unlink "$destination/SKILL.md"
            rmdir "$destination"
        fi
    elif [[ -e "$destination" || -L "$destination" ]]; then
        if [[ "$destination" == "$HOME/.local/bin/kiri" ]]; then
            echo "Kept $destination. Use $source for Kiri." >&2
            return
        fi
        echo "Skill conflict at $destination. Existing files were preserved." >&2
        exit 1
    fi

    case "$mode" in
        install)
            mkdir -p "$(dirname "$destination")"
            ln -s "$source" "$destination"
            ;;
        verify)
            echo "Missing Kiri link at $destination" >&2
            exit 1
            ;;
    esac
}

register_entry "$app/Contents/MacOS/Kiri" "$HOME/.local/bin/kiri"
for skill in install-kiri kiri-screenshot; do
    for root in "$HOME/.agents/skills" "$claude_home/skills"; do
        register_entry "$app/Contents/Resources/Skills/$skill" "$root/$skill" \
            "/Applications/Kiri.app/Contents/Resources/Skills/$skill"
        if [[ "$mode" == verify ]]; then
            cmp ".agents/skills/$skill/SKILL.md" "$root/$skill/SKILL.md"
        fi
    done
done
