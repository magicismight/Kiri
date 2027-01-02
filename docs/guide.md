# Shortcuts and tools

Press **⌃⌘A** to start a capture. Click a window or drag over an area. Double-click an empty spot inside the selection to copy it and open the preview.

## Draw annotations

| Shortcut | Tool |
| --- | --- |
| R | Rectangle |
| A | Arrow |
| L | Straight line |
| P | Pen |
| T | Text |
| B | Black out |
| M | Pixelate |
| V | Select or move |

Drag again to draw another mark with the same tool, even after undo or redo. Hold **Shift** while drawing a straight line or arrow to snap it to horizontal, vertical or 45°.

Press **V** or **Esc** to switch to selection. While dragging, **Esc** cancels only the current stroke. With the pen or pixelation brush, a click draws a dot, so press **V** before double-clicking to preview.

## Edit and share

Drag an edge or a corner to change the crop. Switch between **Selection** and **Full image** to see the surrounding area without changing the crop.

In selection mode, drag an annotation to move it. Select a line or arrow and drag either end to redirect it. Double-click a line or arrow to add a label. Press **Return** to finish editing text or a label and return to selection.

- **Copy** puts the latest PNG on the clipboard. If you edit after double-clicking, copy again before pasting.
- Hold **Drag** beside **Copy** and drop the PNG into a website, another app or Finder. The preview stays open and the clipboard stays unchanged.
- **⌘O** opens a saved PNG from Kiri’s main window. Marks already in a PNG are part of the image.

| Shortcut | Action |
| --- | --- |
| ⌘A | Select the current display during capture, reset the crop in preview or select text while typing |
| ⇧⌘A | Select all displays during capture |
| ⌃A | Select all annotations on the canvas |
| Arrow keys | Move selected annotations |
| Delete | Remove selected annotations |
| ⌘Z | Undo the last edit |
| Esc | Clear the selection or leave the current tool |

## Hide private details

Press **B** and drag a black rectangle over private information **before double-clicking**. Check the exported PNG before sharing it.

For a pixelated effect, press **M** and brush over an area. Hold **Shift** for a straight stroke. In the style menu, adjust the brush and block sizes or choose **Rectangle**. Press **V** to return to selection. Pixelation can leave details recognizable.

## Open a screenshot from an agent

Edit links work in Kiri 1.8 or later on the same Mac. Choose **Edit in Kiri** in the agent’s reply. The crop and marks stay editable even if the original window has changed. Copying, dragging or saving a PNG leaves the agent’s document unchanged.

Keep the link and the `.kiri` document private. Both reveal the original image, including anything you covered up. Share the exported PNG.

If the chat app blocks the link, ask the agent for the Terminal command to open it. If the document moved, changed or expired, ask for a new link.

## Mac app

Kiri requires Apple silicon and macOS 26 or later. Open the DMG and drag Kiri to Applications. The app isn’t notarized. If macOS blocks the first launch, see [Apple’s guidance](https://support.apple.com/en-us/102445).

Kiri follows your Mac’s language preferences. Open Kiri to choose a language, change the capture shortcut or manage **Allow agent screenshots**. Use **•••** beside the shortcut or agent setting to undo or reset it. Only you can restore agent access or grant macOS screen recording permission.

The first launch registers skills for Codex and Claude Code. Agents can annotate existing PNGs and return edit links with the DMG app. Live agent capture also needs the background service from the [source installer](../.agents/skills/install-kiri/SKILL.md).

Choose **Check for updates** to check for a newer release. The result stays until you quit Kiri. For a source installation, ask your agent to update the checkout and run the installer again.

[Install or update with an agent](../.agents/skills/install-kiri/SKILL.md) · [Agent commands and settings](../.agents/skills/kiri-screenshot/SKILL.md)
