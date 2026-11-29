<p align="center">
  <img src="assets/header.png" alt="jogucap" width="800">
</p>

<p align="center">
  A tiny native macOS screenshot tool that lives in your menu bar.<br>
  Grab an area, scribble an arrow on it, hit <kbd>⌘</kbd><kbd>C</kbd>, paste anywhere.
</p>

---

## Features

- **Area & full-screen capture** with your own global shortcuts (menu bar → Settings…)
- **Minimal editor** that opens right after capture: arrows, rectangles and text in any color
- **⌘C copies the annotated image and closes the editor**, no matter what's selected
- Lives in the menu bar: no Dock icon, no clutter
- Pure AppKit, no dependencies, ~1.6k lines of Swift

## Install

Download **jogucap.dmg** from the [latest release](https://github.com/Jogurat/jogucap/releases/latest), open it and drag **jogucap** into Applications.

jogucap isn't notarized by Apple, so the first launch is blocked: open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** (or run `xattr -dr com.apple.quarantine /Applications/jogucap.app`). On first capture, allow **Screen Recording**.

## Shortcuts

| | |
|---|---|
| <kbd>⌘</kbd><kbd>⇧</kbd><kbd>2</kbd> | Capture area (<kbd>Space</kbd> toggles window capture, <kbd>Esc</kbd> cancels) |
| <kbd>⌘</kbd><kbd>⇧</kbd><kbd>1</kbd> | Capture full screen |
| <kbd>R</kbd> <kbd>A</kbd> <kbd>T</kbd> | Rectangle (default), arrow, text |
| <kbd>1</kbd> <kbd>2</kbd> <kbd>3</kbd> | Small / medium / large |
| <kbd>⌘</kbd><kbd>C</kbd> | Copy image & close |
| <kbd>⌘</kbd><kbd>S</kbd> | Save as PNG |
| <kbd>⌘</kbd><kbd>Z</kbd> / <kbd>⌘</kbd><kbd>⇧</kbd><kbd>Z</kbd> | Undo / redo |
| <kbd>⌫</kbd> · <kbd>←↑↓→</kbd> | Delete / nudge selected (<kbd>⇧</kbd> = 10pt) |
| <kbd>Esc</kbd> | Deselect, then close |

Drag shapes to move them, drag their handles to resize (the corner dot on text scales the font), hold <kbd>⇧</kbd> for squares and 45° arrows, double-click text to edit.

## Build

Requires macOS 13+ and the Xcode Command Line Tools.

```sh
./build.sh           # → build/jogucap.app
./build.sh install   # → /Applications/jogucap.app, then launches it
./scripts/make_dmg.sh  # → dist/jogucap-<version>.dmg (universal: Apple Silicon + Intel)
```

On first capture macOS asks for **Screen Recording** permission. Builds are signed with a local self-signed identity (created in `.signing/` on first build) so the permission survives rebuilds.
