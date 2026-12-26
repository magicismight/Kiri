---
name: install-kiri
description: Install, update, or verify the Kiri screenshot app, its CLI, and its local agent skills on macOS.
---

# Install Kiri

Requires Apple silicon, macOS 26 or later, and the macOS 26 SDK with Swift 6.

Use a checkout of `magicismight/Kiri` at the requested revision. If needed, clone it with `gh repo clone magicismight/Kiri`. For updates, preserve local edits and use a fast-forward or a separate checkout.

Run from the repository root in the logged-in user's session.

```sh
./test.sh
./install.sh
```

Stop on failure. The installer signs the app, installs it in `~/Applications`, starts its per-user LaunchAgent and links the CLI and both skills. If Kiri has an active capture, let the user finish it before retrying. Reuse the existing signing identity to preserve screen access. If Keychain prompts, the user approves `codesign` in macOS.

```sh
app="$HOME/Applications/Kiri.app"
codesign --verify --strict "$app"
launchctl print "gui/$(id -u)/io.github.magicismight.Kiri" | grep 'state = running'
"$HOME/.local/bin/kiri" status
```

Verify the reported version matches `Resources/Info.plist` and that both `~/.agents/skills/{install-kiri,kiri-screenshot}/SKILL.md` files are readable. If the installer reports a name conflict, preserve the existing file and use the bundled command at `$app/Contents/MacOS/Kiri`.

If the app needs access, open Kiri and let the user drag it into **Screen & System Audio Recording**, enable it and reopen if prompted. Live captures use the installed app’s screen access. Report the installed version and any remaining user action. A fresh agent session may be needed to discover the skills.
