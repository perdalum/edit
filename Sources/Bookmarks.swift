import AppKit

// Feed the standard Use Selection for Find action without changing the document selection.
private final class BookmarkQuery: NSObject, NSTextFinderClient {
    let string = "🔖"
    var firstSelectedRange: NSRange { NSRange(location: 0, length: string.utf16.count) }
}

extension EditorWindowController {
    private static let bookmark = BookmarkQuery()

    var canToggleBookmark: Bool {
        textView.isEditable && !textView.hasMarkedText() && textView.selectedRanges.count == 1
    }

    // Use the logical line, including any leading indentation. AppKit offsets are UTF-16.
    var bookmarkRange: NSRange {
        let text = textView.string as NSString
        let caret = NSRange(location: textView.selectedRange().location, length: 0)
        let line = text.lineRange(for: caret)
        let marker = text.range(of: Self.bookmark.string, options: [.anchored, .literal], range: line)
        return marker.location == NSNotFound ? NSRange(location: line.location, length: 0) : marker
    }

    @objc func toggleBookmark(_ sender: Any?) {
        guard canToggleBookmark else { return }
        let range = bookmarkRange
        let replacement = range.length == 0 ? Self.bookmark.string : ""
        let selection = textView.selectedRange()
        let delta = replacement.utf16.count - range.length
        func adjusted(_ offset: Int) -> Int { max(range.location, offset + delta) }

        textView.breakUndoCoalescing()
        textView.insertText(replacement, replacementRange: range)
        textView.breakUndoCoalescing()
        let start = adjusted(selection.location)
        textView.setSelectedRange(NSRange(location: start, length: adjusted(NSMaxRange(selection)) - start))
        textView.scrollRangeToVisible(textView.selectedRange())
    }

    @objc func findBookmarks(_ sender: Any?) { findBookmark(.showFindInterface) }
    @objc func nextBookmark(_ sender: Any?) { findBookmark(.nextMatch) }
    @objc func previousBookmark(_ sender: Any?) { findBookmark(.previousMatch) }

    private func findBookmark(_ action: NSTextFinder.Action) {
        if action != .showFindInterface { window?.makeFirstResponder(textView) }
        let finder = NSTextFinder()
        finder.client = Self.bookmark
        finder.performAction(.setSearchString)
        let item = NSMenuItem()
        item.tag = action.rawValue
        textView.performTextFinderAction(item)
    }
}
