# Edit

Edit is a native plain-text editor for macOS 14 or later, written in Swift with AppKit. Use it for notes, Markdown, Org files, CSV and TSV data, or any other plain-text file, including files without an extension.

## Editing

Hold **Option** and drag across several lines to select a rectangular block. The selection follows the visible width of the text in either font mode. Switch to a monospaced font to line up character columns.

Each window has its own font mode, zoom, line wrapping, and full-screen text width. Resize a window to change the available writing space. In full screen, use **View → Text Width** to adjust the centered column or choose **Use Full Width**.

Use **Edit → Settings…** to choose the proportional and monospaced fonts and set the text and background colors for each theme. The theme applies across windows. **System** follows macOS appearance, and **Dark** starts with amber text on a near-black background.

| Action | Shortcut or gesture |
| --- | --- |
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

Edit is available under the [MIT License](LICENSE).
