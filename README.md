# Kiri

Kiri is a macOS screenshot app for people and their agents. Capture once, then take turns marking up the same image, even after the screen changes.

[Download for Mac](https://github.com/magicismight/Kiri/releases/latest) · [Website](https://magicismight.github.io/Kiri/) · [Capture and annotate](.agents/skills/kiri-screenshot/SKILL.md)

## Install

Kiri requires a Mac with Apple silicon and macOS 26 or later.

- **Mac app** — Open the DMG and drag Kiri to Applications. On first launch, Kiri registers the `install-kiri` and `kiri-screenshot` skills for Codex and Claude Code. Existing skills with those names stay in place. This build isn’t notarized. If macOS blocks the first launch, see [Apple’s guidance](https://support.apple.com/en-us/102445).
- **Mac app with live agent capture** — [Install with an agent](.agents/skills/install-kiri/SKILL.md) or run `./install.sh` from a source checkout. This registers both skills and sets up the `kiri` command and background capture service.

Click **Check for updates** in the main window to check GitHub for a newer stable release. The result stays until you quit Kiri. If an update is available, click **View update** to open the release page. If you installed Kiri with agent support, update your source checkout and run `./install.sh` again.

## Capture and annotate

![Kiri editor](docs/editor.png)

Capture a menu with **⌃⌘A**. Double-click to copy the selection and open the preview. You can paste the PNG right away. Drag an edge to crop or click a mark to edit it.

Switch between **Selection** and **Full image** to zoom without changing the crop.

During capture, press **⌘A** to select the display under the pointer or **⇧⌘A** to select all displays. In the preview, **⌘A** resets the crop. While editing text, **⌘A** selects the text.

Press **⌃A** (Control-A) on the canvas to select all annotations without changing the crop. Drag a selected mark or use the arrow keys to move them together. Press **Delete** to remove them or **Esc** to clear the selection.

To hide sensitive information, press **B** and drag a solid black rectangle over it **before double-clicking**. Double-clicking copies the current image. If you make changes in the preview, click **Copy** again before pasting.

Press **M** and brush over an area to pixelate it. Click for a single spot or hold **Shift** while dragging for a straight line. Keep brushing as needed. **⌘Z** undoes one stroke. Press **Esc** or **V** to switch back to selection before double-clicking.

In the style menu, adjust **Brush size** to cover more or less with each stroke. **Block size** controls the size of the pixels. Choose **Rectangle** to cover a rectangular area in one drag. Pixelation can leave details recognizable. Use **Black out** for private data and share the exported PNG.

To export the selection with your latest edits, hold **Drag** next to **Copy** and drop the PNG into Finder or another app. The preview stays open and the clipboard stays unchanged.

Click **Take screenshot** or close the window and use your shortcut anytime. Kiri keeps running in the background. To mark up a saved PNG, reopen Kiri and press **⌘O**. Existing marks in a PNG are part of the image.

## Hand a screenshot to a person

Run `kiri capture --front --format kiri` to take a screenshot without opening a window or changing the clipboard. To mark up an existing image, add `--format kiri` to the annotation command as shown below.

Show the returned `preview` and link **Edit in Kiri** to the exact `editURL`. Clicking it opens the preview window with each mark editable. Adjust the crop or move an arrow, then drag the PNG into an upload area. Copy, drag and save leave the agent’s document unchanged.

The `kiri://edit/…` link is local to this Mac. If the chat app blocks custom links, run `open 'URL'` in Terminal with the returned URL. Links stop working if the document moves, changes or temporary storage is cleared. Keep edit links private. They give access to the original pixels, including covered areas.

## Keep marks editable in the CLI

For a one-off screenshot, `kiri capture` and `kiri annotate` write a single PNG by default. For a review that may continue in another session, an agent can choose `--format kiri` or give the output a `.kiri` extension. The choice applies to that command only. Use `-o` to keep the result beyond temporary storage.

Use `{"type":"redact","rect":[80,90,140,44]}` to cover an area in black. For pixelation, use `{"type":"mosaic","points":[[80,90],[140,90]],"width":32,"blockSize":12}` for a brush stroke or `{"type":"mosaic","rect":[80,90,140,44]}` for a rectangle. Coordinates are output pixels from the top left. Rectangles use `[x,y,width,height]`.

```sh
kiri annotate original.png --format kiri -o review.kiri \
  --marks '[{"type":"arrow","id":"save","from":[260,160],"to":[140,100]}]'
kiri inspect review.kiri --json
# Use the revision from inspect to move just the arrow tip.
rev=$(kiri inspect review.kiri | plutil -extract revision raw -)
kiri edit review.kiri --rev "$rev" --id save --patch '{"to":[160,110]}' -o v2.kiri
kiri export v2.kiri -o final.png
```

Each `.kiri` directory contains the unmarked `source.png`, versioned `marks.json` and a rendered `preview.png`. Move the whole directory to continue elsewhere. Kiri assigns IDs to marks that lack one. Each edit writes a new directory and keeps the previous version. Use `kiri edit --help --json` for adding and deleting marks. Reading, editing and exporting a document work offline without screen access.

Share the exported PNG. Opening a PNG directly, including `preview.png`, keeps the existing marks flattened.

## Configure Kiri

Kiri follows your Mac’s preferred languages. Choose a language under **Language** in the main window to switch immediately. Choose **Follow system** to use your Mac’s preferences again.

Open Kiri to record a shortcut or change **Allow agent screenshots**. Use the **•••** menu beside either setting to undo its last change or reset it to the default. Both settings apply immediately to your macOS account on this Mac.

| Setting | Default | Choices |
| --- | --- | --- |
| `shortcut` | ⌃⌘A | Combine Ctrl, Option or Cmd with a letter or digit. Shift is optional. The CLI accepts `ctrl+cmd+a` or `⌃⌘A` and uses ANSI key positions. |
| `agentEnabled` | On | `false` blocks agent screenshots and window listing. Only a person in Kiri can turn access back on, including through undo or reset. |

Changing a shortcut needs no screen access. For live capture, run `kiri status --json`. The Kiri switch (`agentEnabled`) and macOS permission (`screenCapture`) must both be on for `agentCaptureReady` to be true. Kiri can read the system permission. Only the person can grant it in System Settings.

When capture is blocked, `humanAction.kind` identifies the decision. Respect an `app_access` opt-out in Kiri. For `system_permission`, explain what needs screen access and show the person the location in System Settings. Check status again after their decision. Editing an existing PNG remains available either way.

Run `kiri config --help --json` for offline help or `kiri config list --json` for the current settings. If `kiri` is outside your shell’s search path, use the CLI path from installation.

```sh
kiri config get shortcut --json
# Use the revision returned by get. This example starts at revision 0.
kiri config set shortcut ctrl+shift+cmd+k --rev 0 --json
kiri config undo shortcut --rev 1 --json
```

Each edit returns the updated setting. Compare `saved` with `effective` and check `pending` for any remaining step. A shortcut conflict preserves the previous binding. If an edit returns `stale_revision`, read that setting again before deciding whether to retry.

Use `kiri config reset shortcut --rev N --json` with the current revision to follow the default. Undo restores the previous choice, including whether it followed the default. Each setting keeps its own revision and one undo step across restarts.

Kiri follows the [Agent-Friendly App Guidelines](https://github.com/magicismight/agent-friendly-app-guidelines). [MIT license](LICENSE).
