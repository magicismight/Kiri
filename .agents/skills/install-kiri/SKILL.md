---
name: install-kiri
description: Install, update, or verify Kiri on macOS, including its CLI and the local skills for Codex and Claude Code.
---

# Install Kiri

Use the requested revision of `magicismight/Kiri`. If needed, run `gh repo clone magicismight/Kiri` or clone the GitHub URL with Git. If access fails, report the repository access requirement. Preserve local edits when updating.

Run from the checkout root as the signed-in Mac user. A source build needs Apple silicon, macOS 26+, Swift 6 and the macOS 26 SDK or newer. Check `xcrun --sdk macosx --show-sdk-version` if the toolchain is missing or outdated.

For installation or update, run `./test.sh && ./install.sh`. For verification alone, run `./install.sh --verify`. Installation already includes verification. The installer needs access to the user’s Applications folder, login Keychain, LaunchAgents, CLI and skill directories. Use the client's permission flow if sandboxed.

The installer checks the signed app, version, launch agent and both skill folders under `~/.agents/skills` and `~/.claude/skills` (or `$CLAUDE_CONFIG_DIR/skills`). It prints the local service status. Preserve conflicting files. For an active capture, wait until it closes. Reuse the existing signing identity and let the user handle any Keychain prompt.

Report app installation separately from live capture readiness. If `screenCapture` is false, open Kiri so the user can enable **Screen & System Audio Recording** and reopen it if prompted. Respect a disabled `agentEnabled` setting. Recheck with `./install.sh --verify`.

If a client is available, check for `install-kiri` and `kiri-screenshot` in a fresh session outside the checkout. Report any discovery checks you could not run.
