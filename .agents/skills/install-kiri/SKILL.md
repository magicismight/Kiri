---
name: install-kiri
description: Install, update, or verify Kiri on macOS, including its CLI and the local skills for Codex and Claude Code.
---

# Install Kiri

Use the requested revision of [magicismight/Kiri](https://github.com/magicismight/Kiri). Clone the public HTTPS URL with Git in a fresh directory if needed. Preserve local edits when updating.

## Install

Opening Kiri from Applications after a DMG install registers both skills for Codex and Claude Code. The source installer also sets up the `kiri` command and the login service for live agent capture and settings.

Run `./install.sh` once from the checkout as the signed-in Mac user. It checks prerequisites, tests, builds, signs, registers and verifies Kiri. A matching installation reuses the running app. For inspection only, use `./install.sh --check`. For verification only, use `./install.sh --verify`.

Use the client’s approval flow for the installer if sandboxed. It needs access to the user’s Applications folder, login Keychain, LaunchAgents, CLI and skill directories, and local XPC. Reuse the local signing identity. Let the person handle any Keychain prompt. Preserve conflicting files and wait for an active capture to finish.

Apple silicon and macOS 26+ are required. The installer selects a compatible Xcode or Command Line Tools for this build. If Git or developer tools are missing, start `xcode-select --install` when authorized and leave Apple’s confirmation to the person. For `toolchain_required`, check for an update with Swift 6 and the macOS 26 SDK or newer. Retry after setup.

## Read the receipt

- Report `installation`, version, build and `ready`. Use the returned `cli` path even if the shell cannot find `kiri`. PNG annotation works without screen access.
- For `screen_capture_permission`, bring Kiri forward and let the person enable it in **Screen & System Audio Recording**. Reopen if prompted. Respect `agent_capture_disabled`. For `shortcut_unavailable`, show Kiri’s shortcut settings and leave the choice to the person.
- After a grant or a client sandbox error such as `service_unavailable`, run `./install.sh --verify` with local XPC access. Avoid reinstalling to fix a permission.
- Check `install-kiri` and `kiri-screenshot` in available clients from a fresh session outside the checkout. Both directories are linked under `~/.agents/skills` and `~/.claude/skills` (or `$CLAUDE_CONFIG_DIR/skills`). Distinguish registration from confirmed client discovery.
