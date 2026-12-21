# Changelog

## 1.1.0 — 2026-12-21

Tagged `version-1.1.0`.

### Editing

- Added inline bookmarks. **⌘B** toggles `🔖` at the start of a line. **⌘K** and **⇧⌘K** use standard Find to search for the glyph in either direction.
- Added **Expand Selection** (⌃.) and **Shrink Selection** (⇧⌃.) to step from word to sentence to paragraph and back to the original selection. Blank lines separate paragraphs.

### Terminal typing

- Gave Light and Dark independent fonts, sizes and default font modes. Light starts with Courier at 18 pt and Dark with Glass TTY VT220 at 20 pt. System follows macOS appearance.
- Redesigned Settings with side-by-side previews, a theme switcher and separate controls to restore each theme’s fonts and colors. Existing font choices are preserved.
- Made each window remember its font switch and terminal preset separately for Light and Dark.
- Added three terminal font presets under **View → Terminal Font**. Each window can use its own preset.
- Added optional **Terminal Tick** and **Mechanical** keyboard sounds with a volume control and a preview. Sound is off by default.
- Tuned the Mechanical Space and Backspace clicks to sound closer to a regular key and removed the second impact from Space. Forward Delete uses the Backspace sound.
- Added **View → Typewriter Scrolling** for individual windows. The active line follows soft wraps and stays in place even at the beginning and end of a document.
- Added a shared **Line position** setting for typewriter scrolling. Choose **Middle of Window** (the default) or **20% from Top**.

## 1.0.0 — 2026-12-20

First release, tagged `version-1.0.0`.

### Editing and appearance

- Added native macOS document windows, tabs, find and replace, printing, and Help menu search.
- Added Option-drag rectangular selection in proportional and monospaced fonts.
- Added per-window font switching, line wrapping, and 50–400% text zoom with trackpad pinch support.
- Added an adjustable full-screen text column. In windowed mode, the text area follows the window width.
- Added System, Light, and amber-on-dark appearance options with configurable fonts and colors.

### Files and recovery

- Added autosave, version browsing, and support for custom filenames and extensionless files.
- Preserved existing line endings, byte-order marks, and supported text encodings. Added bounded encoding previews and background validation for large files.
- Protected saves and autosaves against silent character substitutions. Added UTF-8 export with safeguards against overwriting open documents.
- Preserved the caret, selections, and scroll position where possible when reloading externally edited files.

### Release build

- Enabled the hardened runtime and excluded the debugger entitlement from Release builds.
