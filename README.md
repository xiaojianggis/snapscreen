# SnapScreen

A small macOS menu bar screenshot tool.

Press **⌘⇧D** anywhere, point at a window (it is detected and highlighted automatically) and click. The screenshot is **copied to the clipboard right away**, so you can paste it with **⌘V** into Slack, Mail, Messages, Notes, Docs and so on. You can also save it as a file.

## Using it

| Action | What happens |
| --- | --- |
| **⌘⇧D** | Start a capture. The screen dims. |
| Move the mouse | The window under the cursor is highlighted, with its app name and size. |
| Click | Capture the highlighted window (or the whole display if no window is under the cursor). |
| Drag | Capture any rectangle you draw. |
| Esc or right-click | Cancel. |

## Editing the screenshot

After you click, the screenshot is copied to the clipboard and the **editor** opens:

| Tool | Key | How |
| --- | --- | --- |
| Select / move | V | Click a mark to select it, drag to move it, Delete to remove it. Double-click text to edit it. |
| Rectangle | R | Drag. Hold ⇧ for a square. |
| Circle / ellipse | O | Drag. Hold ⇧ for a circle. |
| Arrow | A | Drag from tail to tip. Hold ⇧ for 45° steps. |
| Pen | P | Draw freehand lines. |
| Text | T | Click where the text goes, type, press Return. |
| Blur | B | Drag over anything you want to hide (passwords, names, emails). |

- Pick a color from the swatches (or any color with the color well) and a size: **S / M / L** sets line thickness and text size. Changing the color or size while a mark is selected changes that mark.
- **⌘Z** undo, **⇧⌘Z** redo.
- **Copy** (⌘C), **Save** (⌘S, to your save folder) and **Save As…** (⇧⌘S) use the edited image.
- **Done** (Return), Esc or closing the window keeps your edits: the edited image goes to the clipboard (and to your save folder if auto-save is on).
- Don't want the editor every time? Turn off **Open Editor After Capture** in the menu bar menu; you can still use **Edit Last Screenshot…**.

After each capture (or after the editor closes) a small preview appears in the bottom-right corner:

- **Save** (⌘S) writes a PNG to your save folder (Desktop by default), named like `SnapScreen 2026-12-19 at 09.51.03.png`.
- **Save As…** lets you pick the name, folder and format (PNG or JPEG).
- It closes by itself after a few seconds; hover over it to keep it open.

From the menu bar icon you can also:

- **Save Last Screenshot…**
- Turn on **Also Save Every Screenshot to Folder** to keep a file of every capture automatically.
- **Choose Save Folder…** and **Open Save Folder**.

## Build and run

Needs macOS 14 (Sonoma) or newer and the Xcode command line tools (`xcode-select --install`).

```bash
./scripts/build-app.sh
open build/SnapScreen.app
```

The first time you capture, macOS asks for **Screen Recording** permission. Allow SnapScreen in
System Settings → Privacy & Security → Screen & System Audio Recording, then quit and reopen the app.
Because the build is signed ad-hoc, macOS may ask again after you rebuild.
