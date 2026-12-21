# Edit

Edit is a native plain-text editor for macOS 14 or later, written in Swift with AppKit. Use it for notes, Markdown, Org files, CSV and TSV data, or any other plain-text file, including files without an extension.

## Typewriter and terminal themes

Choose **Light** in **View → Editor Theme** for a typewriter page in Courier at 18 pt. Choose **Dark** for an amber DEC terminal in Glass TTY VT220 at 20 pt. **System** follows macOS, switching fonts and colors together. Press **⇧⌘L** to cycle through the three options.

Open **Edit → Settings…** to compare the Light and Dark previews side by side. In each column, select **Monospaced** or **Proportional** as the default, then choose a font, point size, text color and background. Each theme remembers both fonts. Try **American Typewriter** for a proportional typewriter face in Light.

Edit keeps previously saved font choices. **Restore Defaults** resets the fonts and colors in just that column. To switch between the two fonts in one window, press **⇧⌘M**. Edit remembers that switch separately for each theme in the window.

### Terminal font presets

| Preset | What to look for |
| --- | --- |
| [Glass TTY VT220](https://caglrc.cc/glasstty/) at 20 pt | The author traced the [rendered VT220 ROM glyphs](https://vt100.net/dec/vt220/glyphs). At 100% zoom, 80 characters occupy 800 points before margins. Try 200% to see the scan lines. |
| [Matrix Mono Raster](https://friedorange.github.io/MatrixSans/) at 20 pt | Wider letters and a 5×7 grid reminiscent of the [MINI-TEC 2402](https://www.bitsavers.org/pdf/tec/3154-02_MINI-Tek_DATA-SCREEN_Terminals_Product_Description_Manual_Dec78.pdf). Try this for a broader range of mathematical symbols. |
| [VT323](https://fonts.google.com/specimen/VT323) at 24 pt | A narrower, more solid design based on the DEC VT320. |

Try the same text in two windows, for example `Rødgrød med fløde   ÆØÅ æøå   0O 1lI   []{}   π ≤ ∑`. macOS substitutes another font for missing characters, which can affect column alignment.

Choose a preset under **View → Terminal Font** to override the monospaced font for the current window and theme. Switching themes leaves the preset behind until you switch back. Choose **Use Settings** in the same menu to return to that theme’s default. Presets leave print fonts and the font settings in other windows unchanged. If a separate family named **VT220 ROM** is installed, it also appears in the menu.

### Keyboard sound

In **Edit → Settings… → Keyboard Sound**, choose **Terminal Tick** for a short electronic click or **Mechanical** for a click that varies by key. In Mechanical mode, Space sounds slightly lower and longer than a regular key. Backspace and forward Delete sound slightly higher and shorter. Return has its own distinct sound.

Adjust the volume and press **Test** to preview a regular keystroke. To compare the other sounds, type in an editable document. The setting applies to all document windows. Command and Control shortcuts, navigation keys and key repeats stay silent. All five sounds were synthesized for this experiment.

### Typewriter scrolling

Enable **View → Typewriter Scrolling** in each window where you want the active line to stay in place. Under **Edit → Settings… → Typewriter Scrolling**, set **Line position** to **Middle of Window** (the default) or **20% from Top** (around line 6 when 30 lines fit). Edit remembers your choice and applies it immediately to all windows using typewriter scrolling. The position adjusts as you resize the window.

The editor follows soft wraps and adds space above and below the text so even the first line and a blank line after Return can reach the chosen position. The extra space is purely visual. Scroll freely to read, then type or move the caret to resume tracking. Selecting text, including an Option-drag block, suspends tracking.

## Bookmarks

Press **⌘B** to insert `🔖` as the first character of the current line, before any indentation. Press **⌘B** again on that line to remove it. Both edits support Undo. The glyph is ordinary text, so it travels with the file when you save, copy or share it. Use a Unicode encoding such as UTF-8 to save emoji.

Choose **Bookmarks → Find Bookmarks…** to open the standard Find bar with `🔖` as the search term. **⌘K** and **⇧⌘K** search forward and backward for that glyph anywhere in the document, including markers you typed yourself. Continue the search with **⌘G** or **⇧⌘G**.

## Editing

Press **Control–Period** repeatedly to select the word at the caret, then its sentence, then its paragraph. **Shift–Control–Period** retraces those steps back to the original caret or selection. You can also use **Edit → Expand Selection** and **Edit → Shrink Selection**. Identical ranges count as one step.

- A sentence ends at a period, question mark, exclamation mark or ellipsis followed by whitespace or the end of the paragraph. Closing quotes and brackets stay selected. Edit skips decimal points and common abbreviations such as `Dr.` and `f.eks.`. The end of a paragraph also ends an unfinished sentence.
- A paragraph is a block of text between blank lines or document edges. A line containing only spaces or tabs counts as blank. A single line break stays inside the paragraph and can occur mid-sentence.

Hold **Option** and drag across several lines to select a rectangular block. The selection follows the visible width of the text in either font mode. Switch to a monospaced font to line up character columns.

Each window has its own font mode, zoom, line wrapping, and full-screen text width. Resize a window to change the available writing space. In full screen, use **View → Text Width** to adjust the centered column or choose **Use Full Width**.

The editor theme applies across windows. Keyboard sound and typewriter scrolling are optional and start off.

| Action | Shortcut or gesture |
| --- | --- |
| Expand selection | ⌃. |
| Shrink selection | ⇧⌃. |
| Toggle 🔖 at the start of the line | ⌘B |
| Next or previous bookmark | ⌘K or ⇧⌘K |
| Switch between proportional and monospaced fonts | ⇧⌘M |
| Cycle through System, Light, and Dark | ⇧⌘L |
| Zoom in or out | ⌘+ or ⌘−, or pinch on the trackpad |
| Reset zoom to 100% | ⌘0 |
| Toggle line wrapping | ⌃⌘W |
| Enter or leave full screen | ⌃⌘F |
| Narrow or widen the full-screen column | ⌥⌘, or ⌥⌘. |
| Find and replace | ⌥⌘F |
| Search the Help menu on a Danish keyboard | ⇧⌘7 |

## Saving files

New documents use UTF-8. Edit keeps the file's existing line endings and uses the first one it finds when you press Return. It preserves the detected or selected encoding and any byte-order mark. If Edit asks you to choose an encoding, check the preview for characters such as accented letters before opening the file.

If a save would change a character, choose **File → Save a UTF-8 Copy…** and select a new filename. The copy contains your edits. The open document still uses its original encoding. Open the copy to continue editing in UTF-8.

Edit uses macOS autosave and document versions. To inspect earlier versions, choose **File → Revert To → Browse All Versions…**.

## Build and run

Open `Edit.xcodeproj` in Xcode, select the **Edit** scheme and **My Mac**, then press **⌘R**. The project uses only Apple frameworks.

To build a local Release app from the repository root with Xcode's command-line tools, run

```sh
xcodebuild -project Edit.xcodeproj -scheme Edit -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath .build \
  CONFIGURATION_BUILD_DIR="$PWD/build" build
open build/Edit.app
```

The Release configuration uses ad hoc signing and the hardened runtime for local use.

## Run the tests

Run the suite in a logged-in macOS desktop session. The tests open editor windows, enter full screen, and exercise native menus and mouse tracking.

```sh
xcodebuild -project Edit.xcodeproj -scheme Edit -destination 'platform=macOS' \
  -derivedDataPath .build -parallel-testing-enabled NO test
```

See the [changelog](CHANGELOG.md) for release history.

## License

Edit is available under the [MIT License](LICENSE). The bundled fonts are registered only within Edit. [Glass TTY VT220](https://github.com/svofski/glasstty) is supplied under the [Unlicense](Sources/Fonts/LICENSE-GlassTTY.txt). [Matrix Mono Raster 1.820](https://github.com/FriedOrange/MatrixSans/releases/tag/v1.820) and [VT323](https://github.com/google/fonts/tree/main/ofl/vt323) include their own SIL Open Font License notices for [Matrix Mono](Sources/Fonts/LICENSE-MatrixMono.txt) and [VT323](Sources/Fonts/LICENSE-VT323.txt).
