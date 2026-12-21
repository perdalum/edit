import AppKit
import XCTest
@testable import Edit

@MainActor
final class EditTests: XCTestCase {
    private func openWindow(_ text: String) throws -> (PlainTextDocument, EditorWindowController) {
        let doc = try XCTUnwrap(NSDocumentController.shared.makeUntitledDocument(ofType: "public.plain-text") as? PlainTextDocument)
        try doc.read(from: Data(text.utf8), ofType: "public.plain-text")
        doc.makeWindowControllers()
        let editor = try XCTUnwrap(doc.windowControllers.first as? EditorWindowController)
        editor.showWindow(nil)
        editor.window?.makeKeyAndOrderFront(nil)
        editor.window?.makeFirstResponder(editor.textView)
        editor.window?.contentView?.layoutSubtreeIfNeeded()
        editor.window?.displayIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        return (doc, editor)
    }

    private func optionDrag(in view: NSTextView, from first: Int, to last: Int) throws {
        let window = try XCTUnwrap(view.window)
        func point(at index: Int) -> NSPoint {
            let rect = view.firstRect(forCharacterRange: NSRange(location: index, length: 0), actualRange: nil)
            return window.convertPoint(fromScreen: NSPoint(x: rect.minX + 0.1, y: rect.midY))
        }
        let start = point(at: first), end = point(at: last)
        XCTAssertNotEqual(start.y, end.y)
        let hit = try XCTUnwrap(window.contentView?.hitTest(start))
        XCTAssertTrue(hit === view || hit.isDescendant(of: view))
        let timestamp = ProcessInfo.processInfo.systemUptime
        func event(_ type: NSEvent.EventType, _ pt: NSPoint, _ step: Int) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: pt, modifierFlags: .option,
                               timestamp: timestamp + Double(step) / 120, windowNumber: window.windowNumber,
                               context: nil, eventNumber: 100 + step, clickCount: 1,
                               pressure: type == .leftMouseUp ? 0 : 1)!
        }
        // AppKit runs a nested tracking loop on mouse-down. Supply its drag/up events
        // through the application queue, without moving the user's physical pointer.
        for n in 1...8 {
            let f = Double(n) / 8
            NSApp.postEvent(event(.leftMouseDragged, NSPoint(x: start.x + (end.x - start.x) * f,
                                                            y: start.y + (end.y - start.y) * f), n), atStart: false)
        }
        NSApp.postEvent(event(.leftMouseUp, end, 9), atStart: false)
        view.mouseDown(with: event(.leftMouseDown, start, 0))
    }

    private func checkBlock(_ mode: FontMode) throws {
        let original = "A|Wide|one\nA|Wide|two\nA|Wide|end"
        let (doc, editor) = try openWindow(original)
        defer { doc.close() }
        let tv = editor.textView
        if editor.fontMode != mode { editor.toggleFont(nil) }
        XCTAssertEqual(tv.font?.fontDescriptor.symbolicTraits.contains(.monoSpace), mode == .monospaced)
        try optionDrag(in: tv, from: 2, to: 28)
        let expected = [2, 13, 24].map { NSRange(location: $0, length: 4) }
        XCTAssertEqual(tv.selectedRanges.map(\.rangeValue), expected)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        XCTAssertTrue(tv.writeSelection(to: board, types: tv.writablePasteboardTypes), "\(tv.writablePasteboardTypes)")
        XCTAssertEqual(board.string(forType: .string), "Wide\nWide\nWide")
        tv.deleteBackward(nil)
        XCTAssertEqual(tv.string, "A||one\nA||two\nA||end")
        XCTAssertEqual(doc.file.text, tv.string)
        tv.breakUndoCoalescing()
        doc.undoManager?.undo()
        XCTAssertEqual(tv.string, original)
        XCTAssertEqual(doc.file.text, original)
    }

    func testOptionDragProportional() throws { try checkBlock(.proportional) }
    func testOptionDragMonospaced() throws { try checkBlock(.monospaced) }

    func testRereadingIdenticalTextKeepsSelectionsAndScrollPosition() throws {
        let text = (1...240).map { "Line \($0)\n" }.joined()
        let (doc, editor) = try openWindow(text)
        defer { doc.close() }
        let view = editor.textView
        let ranges = ["Line 12\n", "Line 15\n"].map { NSValue(range: (text as NSString).range(of: $0)) }
        view.setSelectedRanges(ranges, affinity: .upstream, stillSelecting: false)
        view.scrollRangeToVisible((text as NSString).range(of: "Line 200\n"))
        let clip = try XCTUnwrap(view.enclosingScrollView?.contentView)
        let origin = clip.bounds.origin
        XCTAssertGreaterThan(origin.y, 0)
        let affinity = view.selectionAffinity

        // The on-disk encoding can change while the editor's text stays identical.
        let bytes = Data([0xff, 0xfe]) + (try XCTUnwrap(text.data(using: .utf16LittleEndian)))
        try doc.read(from: bytes, ofType: "public.plain-text")
        XCTAssertEqual(view.selectedRanges, ranges)
        XCTAssertEqual(view.selectionAffinity, affinity)
        XCTAssertEqual(clip.bounds.origin, origin)
        XCTAssertEqual(try doc.data(ofType: "public.plain-text"), bytes)
        XCTAssertFalse(doc.isDocumentEdited)
    }

    func testExternalFileChangeKeepsCaretWithSurvivingText() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        let original = "first line\nword under the cursor\nlast line\n"
        try Data(original.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let (opened, _) = try await NSDocumentController.shared.openDocument(withContentsOf: url, display: true)
        defer { opened.close() }
        let doc = try XCTUnwrap(opened as? PlainTextDocument)
        let view = try XCTUnwrap((doc.windowControllers.first as? EditorWindowController)?.textView)
        XCTAssertEqual(view.selectedRange(), NSRange(location: 0, length: 0))
        let caret = (original as NSString).range(of: "cursor").location
        view.setSelectedRange(NSRange(location: caret, length: 0))
        let prefix = "A new line 🍎\n"
        let updated = prefix + original
        try await Task.detached {
            var error: NSError?
            var result: Result<Void, Error>?
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &error) { destination in
                result = Result { try Data(updated.utf8).write(to: destination, options: .atomic) }
            }
            if let error { throw error }
            try XCTUnwrap(result).get()
        }.value
        for _ in 0..<100 where view.string != updated {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(view.string, updated)
        XCTAssertEqual(view.selectedRange(), NSRange(location: caret + prefix.utf16.count, length: 0))
        XCTAssertFalse(doc.isDocumentEdited)
    }

    func testReloadKeepsViewportAndSelectionsWhenLinesMove() throws {
        let text = (1...240).map { "Line \($0)\n" }.joined()
        let (doc, editor) = try openWindow(text)
        defer { doc.close() }
        let view = editor.textView
        let selected = ["Line 12", "Line 15"]
        func ranges(in text: String) -> [NSValue] {
            selected.map { NSValue(range: (text as NSString).range(of: $0)) }
        }
        func visibleText() -> NSString {
            let rect = view.visibleRect.offsetBy(dx: -view.textContainerOrigin.x, dy: -view.textContainerOrigin.y)
            let layout = view.layoutManager!
            let glyphs = layout.glyphRange(forBoundingRect: rect, in: view.textContainer!)
            let range = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            return (view.string as NSString).substring(with: range) as NSString
        }
        view.selectedRanges = ranges(in: text)
        view.scrollRangeToVisible((text as NSString).range(of: "Line 180\n"))
        let visible = visibleText()
        XCTAssertTrue(visible.contains("Line 180"))

        let updated = String(repeating: "Inserted 👋🏽\n", count: 15) + text
        try doc.read(from: Data(updated.utf8), ofType: "public.plain-text")
        XCTAssertEqual(view.selectedRanges, ranges(in: updated))
        XCTAssertEqual(visibleText(), visible)

        try doc.read(from: Data(), ofType: "public.plain-text")
        XCTAssertEqual(view.selectedRanges, [NSValue(range: NSRange(location: 0, length: 0))])
        XCTAssertTrue(view.string.isEmpty)
    }

    func testReloadPreservesSelectionBetweenTwoReplacements() throws {
        let text = "draft\nselect me\nCafe\u{301}"
        let (doc, editor) = try openWindow(text)
        defer { doc.close() }
        let view = editor.textView
        let range = (text as NSString).range(of: "select me")
        view.setSelectedRange(range)
        let updated = "final\nselect me\nCafé"
        try doc.read(from: Data(updated.utf8), ofType: "public.plain-text")
        XCTAssertEqual(Data(view.string.utf8), Data(updated.utf8))
        XCTAssertEqual(view.selectedRange(), range)
    }

    func testDocumentTextIsVisibleWithAndWithoutInlineBookmarks() throws {
        // Render the whole canvas. Checking the text view alone misses a sibling painting over it.
        func visibleInk(in view: NSTextView) throws -> Int {
            let canvas = try XCTUnwrap(view.window?.contentView)
            let bitmap = try XCTUnwrap(canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds))
            canvas.cacheDisplay(in: canvas.bounds, to: bitmap)
            let layout = try XCTUnwrap(view.layoutManager)
            let container = try XCTUnwrap(view.textContainer)
            // Exclude the caret, the margin, and the edges of the text.
            let glyphs = layout.glyphRange(forCharacterRange: NSRange(location: view.string.utf16.count - 8, length: 6), actualCharacterRange: nil)
            let rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
                .offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y)
            let area = canvas.convert(rect, from: view).intersection(canvas.bounds)
            guard !area.isEmpty else { return 0 }
            let scale = CGFloat(bitmap.pixelsWide) / canvas.bounds.width
            let background = try XCTUnwrap(view.backgroundColor.usingColorSpace(.sRGB))
            var ink = 0
            for y in Int((canvas.bounds.height - area.maxY) * scale)..<Int((canvas.bounds.height - area.minY) * scale) {
                for x in Int(area.minX * scale)..<Int(area.maxX * scale) {
                    guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                    let difference = abs(pixel.redComponent - background.redComponent)
                        + abs(pixel.greenComponent - background.greenComponent)
                        + abs(pixel.blueComponent - background.blueComponent)
                    if difference > 0.15 { ink += 1 }
                }
            }
            return ink
        }

        let prefs = Preferences.shared
        let previous = prefs.theme
        defer { prefs.theme = previous }
        for theme in EditorTheme.allCases {
            prefs.theme = theme
            for typed in [false, true] {
                let sample = "Visible text in Edit"
                let (doc, editor) = try openWindow(typed ? "" : sample)
                defer { doc.close() }
                let view = editor.textView
                editor.window?.setFrameAutosaveName("")
                editor.window?.setContentSize(NSSize(width: 520, height: 340))
                if typed { view.insertText(sample, replacementRange: view.selectedRange()) }
                settleLayout()
                XCTAssertGreaterThan(try visibleInk(in: view), 10, "\(theme), typed \(typed), no bookmark")
                editor.toggleBookmark(nil)
                settleLayout()
                XCTAssertGreaterThan(try visibleInk(in: view), 10, "\(theme), typed \(typed), bookmarked")
            }
        }
    }

    func testBookmarkEditsAreUndoableAndPersistAsPlainText() throws {
        let original = "First 🍎\r\n  Æble and tea\r\n"
        let marked = "First 🍎\r\n🔖  Æble and tea\r\n"
        let (doc, editor) = try openWindow(original)
        defer { doc.close() }
        let view = editor.textView
        let menu = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "Bookmarks")?.submenu)
        let toggle = try XCTUnwrap(menu.item(withTitle: "Toggle Bookmark"))
        XCTAssertEqual(toggle.keyEquivalent, "b")
        XCTAssertEqual(toggle.keyEquivalentModifierMask, [.command])
        let selection = (original as NSString).range(of: "Æble")
        view.setSelectedRange(selection)
        let manager = try XCTUnwrap(doc.undoManager)
        manager.groupsByEvent = false
        manager.beginUndoGrouping()
        XCTAssertTrue(view.tryToPerform(try XCTUnwrap(toggle.action), with: toggle))
        manager.endUndoGrouping()
        manager.groupsByEvent = true
        XCTAssertEqual(view.string, marked)
        XCTAssertEqual(view.selectedRange(), (marked as NSString).range(of: "Æble"))
        XCTAssertTrue(editor.validateMenuItem(toggle))
        XCTAssertEqual(toggle.state, .on)
        settleLayout()
        XCTAssertTrue(doc.isDocumentEdited)
        let bytes = try doc.data(ofType: "public.plain-text")
        XCTAssertEqual(bytes, Data(marked.utf8))
        let reopened = PlainTextDocument()
        defer { reopened.close() }
        try reopened.read(from: bytes, ofType: "public.plain-text")
        XCTAssertEqual(reopened.file.text, marked)
        doc.undoManager?.undo()
        XCTAssertEqual(view.string, original)
        doc.undoManager?.redo()
        XCTAssertEqual(view.string, marked)
        view.setSelectedRange((marked as NSString).range(of: "🔖"))
        editor.toggleBookmark(nil)
        XCTAssertEqual(view.string, original)
        XCTAssertEqual(view.selectedRange(), NSRange(location: "First 🍎\r\n".utf16.count, length: 0))
        view.isEditable = false
        XCTAssertFalse(editor.validateMenuItem(toggle))
        editor.toggleBookmark(nil)
        XCTAssertEqual(view.string, original)
    }

    func testBookmarkOnBlankLinesAndSoftWraps() throws {
        let (doc, editor) = try openWindow("")
        defer { doc.close() }
        let view = editor.textView
        editor.toggleBookmark(nil)
        XCTAssertEqual(view.string, "🔖")
        XCTAssertEqual(view.selectedRange(), NSRange(location: 2, length: 0))
        editor.toggleBookmark(nil)
        XCTAssertEqual(view.string, "")
        let long = String(repeating: "abc ", count: 200)
        view.insertText(long + "\n", replacementRange: view.selectedRange())
        editor.toggleBookmark(nil)
        XCTAssertEqual(view.string, long + "\n🔖")
        view.setSelectedRange(NSRange(location: 700, length: 0))
        editor.toggleBookmark(nil)
        XCTAssertEqual(view.string, "🔖" + long + "\n🔖")
        XCTAssertEqual(view.selectedRange(), NSRange(location: 702, length: 0))
    }

    func testBookmarkCommandsUseStandardFind() throws {
        let find = NSPasteboard(name: .find)
        let saved = (find.types ?? []).compactMap { type in find.data(forType: type).map { (type, $0) } }
        defer {
            find.clearContents()
            for (type, data) in saved { find.setData(data, forType: type) }
        }
        let text = "First\n🔖Two\nA typed 🔖 here\n🔖End"
        let (doc, editor) = try openWindow(text)
        defer { doc.close() }
        let view = editor.textView
        let bar = try XCTUnwrap(NSApp.mainMenu)
        let menu = try XCTUnwrap(bar.item(withTitle: "Bookmarks")?.submenu)
        let next = try XCTUnwrap(menu.item(withTitle: "Next Bookmark"))
        let previous = try XCTUnwrap(menu.item(withTitle: "Previous Bookmark"))
        XCTAssertEqual(next.keyEquivalent, "k")
        XCTAssertEqual(next.keyEquivalentModifierMask, [.command])
        XCTAssertEqual(previous.keyEquivalent, "k")
        XCTAssertEqual(previous.keyEquivalentModifierMask, [.command, .shift])
        func perform(_ item: NSMenuItem) throws {
            XCTAssertTrue(view.tryToPerform(try XCTUnwrap(item.action), with: item))
            settleLayout()
        }
        let native = try XCTUnwrap(bar.items.compactMap(\.submenu).compactMap {
            $0.item(withTitle: "Find")?.submenu?.item(withTitle: "Find Next")
        }.first)
        // Start with a different search already active in AppKit.
        view.setSelectedRange((text as NSString).range(of: "End"))
        let useSelection = NSMenuItem()
        useSelection.tag = NSTextFinder.Action.setSearchString.rawValue
        view.performTextFinderAction(useSelection)
        view.setSelectedRange(NSRange(location: 0, length: 0))
        try perform(native)
        XCTAssertEqual(view.selectedRange(), (text as NSString).range(of: "End"))
        view.setSelectedRange(NSRange(location: 0, length: 0))
        try perform(next)
        XCTAssertEqual(find.string(forType: .string), "🔖")
        XCTAssertEqual(view.selectedRange(), (text as NSString).range(of: "🔖"))
        try perform(native)
        XCTAssertEqual(view.selectedRange().location, "First\n🔖Two\nA typed ".utf16.count)
        try perform(previous)
        XCTAssertEqual(view.selectedRange(), (text as NSString).range(of: "🔖"))
        view.setSelectedRange((text as NSString).range(of: "End"))
        view.performTextFinderAction(useSelection)
        try perform(try XCTUnwrap(menu.item(withTitle: "Find Bookmarks…")))
        let scroll = try XCTUnwrap(view.enclosingScrollView)
        XCTAssertTrue(scroll.isFindBarVisible)
        XCTAssertEqual(find.string(forType: .string), "🔖")
        func searchText(in view: NSView) -> [String] {
            if let field = view as? NSTextField { return [field.stringValue] }
            if let field = view as? NSTextView { return [field.string] }
            return view.subviews.flatMap(searchText)
        }
        let fields = searchText(in: try XCTUnwrap(scroll.findBarView))
        XCTAssertTrue(fields.contains("🔖"), "Find bar fields: \(fields)")
        view.setSelectedRange(NSRange(location: 0, length: 0))
        try perform(next)
        XCTAssertTrue(view.window?.firstResponder === view)
        XCTAssertEqual(view.selectedRange(), (text as NSString).range(of: "🔖"))
        try perform(native)
        XCTAssertEqual(view.selectedRange().location, "First\n🔖Two\nA typed ".utf16.count)
        XCTAssertEqual(view.string, text)
        XCTAssertFalse(doc.isDocumentEdited)
    }

    func testSelectionShortcutsExpandAndRetraceTheOriginalCaret() throws {
        let paragraph = "Hello! This is\na longer sentence. More?"
        let text = "Before.\n\n" + paragraph + "\n\nAfter."
        let (doc, editor) = try openWindow(text)
        defer { doc.close() }
        let view = editor.textView
        let window = try XCTUnwrap(editor.window)
        let bar = try XCTUnwrap(NSApp.mainMenu)
        let menu = try XCTUnwrap(bar.items.compactMap(\.submenu).first { $0.item(withTitle: "Select All") != nil })
        let expand = try XCTUnwrap(menu.item(withTitle: "Expand Selection"))
        let shrink = try XCTUnwrap(menu.item(withTitle: "Shrink Selection"))
        XCTAssertEqual(expand.keyEquivalent, ".")
        XCTAssertEqual(expand.keyEquivalentModifierMask, [.control])
        XCTAssertEqual(shrink.keyEquivalent, ".")
        XCTAssertEqual(shrink.keyEquivalentModifierMask, [.control, .shift])
        func press(_ backwards: Bool) throws {
            let flags: NSEvent.ModifierFlags = backwards ? [.shift, .control] : [.control]
            let key = backwards ? ":" : "."
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 47))
            XCTAssertTrue(bar.performKeyEquivalent(with: event))
            settleLayout()
        }
        let source = text as NSString
        let caret = NSRange(location: source.range(of: "longer").location + 3, length: 0)
        view.setSelectedRange(caret)
        for expected in ["longer", "This is\na longer sentence.", paragraph, paragraph] {
            try press(false)
            XCTAssertEqual(view.selectedRange(), source.range(of: expected))
        }
        for expected in ["This is\na longer sentence.", "longer"] {
            try press(true)
            XCTAssertEqual(view.selectedRange(), source.range(of: expected))
        }
        try press(true)
        XCTAssertEqual(view.selectedRange(), caret)
        try press(true)
        XCTAssertEqual(view.selectedRange(), caret)
        XCTAssertFalse(doc.isDocumentEdited)
        XCTAssertEqual(view.string, text)
    }

    func testSelectionHistoryResetsOnManualSelectionAndEdits() throws {
        let text: NSString = "One. Two words! Three."
        let (doc, editor) = try openWindow(text as String)
        defer { doc.close() }
        let view = editor.textView
        view.setSelectedRange(text.range(of: "wo"))
        view.expandSelection(nil)
        XCTAssertEqual(view.selectedRange(), text.range(of: "Two"))
        view.shrinkSelection(nil)
        XCTAssertEqual(view.selectedRange(), text.range(of: "wo"))
        view.expandSelection(nil)
        view.setSelectedRange(text.range(of: "Three"))
        view.shrinkSelection(nil)
        XCTAssertEqual(view.selectedRange(), text.range(of: "Three"))
        view.expandSelection(nil)
        XCTAssertEqual(view.selectedRange(), text.range(of: "Three."))
        view.insertText("Four!", replacementRange: view.selectedRange())
        let afterEdit = view.selectedRange()
        view.shrinkSelection(nil)
        XCTAssertEqual(view.selectedRange(), afterEdit)
        view.expandSelection(nil)
        XCTAssertEqual(view.selectedRange(), (view.string as NSString).range(of: "Four"))
    }

    func testNativeHelpMenuSearch() throws {
        let bar = try XCTUnwrap(NSApp.mainMenu)
        let help = try XCTUnwrap(bar.item(withTitle: "Help")?.submenu)
        XCTAssertTrue(NSApp.helpMenu === help)
        let (doc, editor) = try openWindow("")
        defer { doc.close() }
        let window = try XCTUnwrap(editor.window)
        // A Danish keyboard produces "/" for Shift-7 (hardware key code 26).
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .shift],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, characters: "/", charactersIgnoringModifiers: "/", isARepeat: false, keyCode: 26))
        let opened = expectation(forNotification: NSMenu.didBeginTrackingNotification, object: bar)
        let searchAppeared = expectation(description: "Native Help search field is available")
        let deadline = Date(timeIntervalSinceNow: 3)
        var foundField = false
        let inspect = ClosureTarget {
            guard !foundField else { return }
            // AppKit inserts the search field into the presented menu's accessibility tree.
            let items = help.accessibilityChildren() as? [NSMenuItem] ?? []
            let children = items.compactMap(\.view).flatMap { $0.accessibilityChildren() ?? [] }
            foundField = children.contains { child in
                child is NSSearchFieldCell || (child as? NSAccessibilityProtocol)?.accessibilitySubrole() == .searchField
            }
            if foundField { searchAppeared.fulfill() }
            if foundField || Date() >= deadline { bar.cancelTracking() }
        }
        let timer = Timer(timeInterval: 0.05, target: inspect, selector: #selector(ClosureTarget.performAction),
                          userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .eventTracking)
        defer { timer.invalidate(); bar.cancelTracking() }
        XCTAssertTrue(bar.performKeyEquivalent(with: event))
        wait(for: [opened, searchAppeared], timeout: 4)

    }

    private func settleLayout() {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.045))
    }

    private func assertLinePosition(_ view: NSTextView, fraction: CGFloat = 0.5,
                                    file: StaticString = #filePath, line: UInt = #line) throws {
        settleLayout()
        let clip = try XCTUnwrap(view.enclosingScrollView?.contentView)
        let manager = try XCTUnwrap(view.layoutManager)
        let index = view.selectedRange().location
        let count = (view.string as NSString).length
        let row: NSRect
        if index == count && manager.extraLineFragmentRect.height > 0 {
            row = manager.extraLineFragmentRect
        } else {
            let at = view.selectionAffinity == .upstream && index > 0 ? index - 1 : min(index, count - 1)
            guard at >= 0 else { return XCTFail("Missing insertion line", file: file, line: line) }
            row = manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: at), effectiveRange: nil)
        }
        XCTAssertEqual(row.midY + view.textContainerOrigin.y - clip.bounds.minY, clip.bounds.height * fraction,
                       accuracy: 1, file: file, line: line)
    }

    func testTypewriterScrollAtDocumentEdgesAndWhileEditing() throws {
        let prior = Preferences.shared.typewriterLinePosition
        defer { Preferences.shared.typewriterLinePosition = prior }
        Preferences.shared.typewriterLinePosition = .middle
        let (doc, editor) = try openWindow("")
        defer { doc.close() }
        editor.window?.setFrameAutosaveName("")
        editor.window?.setContentSize(NSSize(width: 640, height: 480))
        editor.window?.layoutIfNeeded()
        let view = editor.textView
        let menu = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "View")?.submenu)
        let item = try XCTUnwrap(menu.item(withTitle: "Typewriter Scrolling"))
        XCTAssertFalse(editor.typewriterScrolling)
        XCTAssertTrue(view.tryToPerform(try XCTUnwrap(item.action), with: nil))
        XCTAssertTrue(editor.validateMenuItem(item))
        XCTAssertEqual(item.state, .on)
        try assertLinePosition(view)
        XCTAssertFalse(doc.isDocumentEdited)
        let text = String(repeating: "Æble 🍎\r\n", count: 100)
        view.insertText(text, replacementRange: view.selectedRange())
        try assertLinePosition(view)
        view.insertText("end", replacementRange: view.selectedRange())
        try assertLinePosition(view)
        view.moveToBeginningOfDocument(nil)
        try assertLinePosition(view)
        view.moveDown(nil)
        try assertLinePosition(view)
        view.setSelectedRange(NSRange(location: 360, length: 0))
        try assertLinePosition(view)
        editor.increaseTextZoom(nil)
        try assertLinePosition(view)
        editor.window?.setContentSize(NSSize(width: 520, height: 381))
        try assertLinePosition(view)
        editor.toggleTypewriterScrolling(nil)
        settleLayout()
        XCTAssertEqual(view.textContainerInset.height, 22)
        XCTAssertEqual(view.string, text + "end")
    }

    func testTypewriterLinePositionSettingUpdatesOpenWindow() throws {
        let prefs = Preferences.shared
        let prior = prefs.typewriterLinePosition
        defer { prefs.typewriterLinePosition = prior }
        prefs.typewriterLinePosition = .middle
        let (doc, editor) = try openWindow(String(repeating: "Line\n", count: 100))
        defer { doc.close() }
        let view = editor.textView
        editor.toggleTypewriterScrolling(nil)
        try assertLinePosition(view)

        let settings = SettingsController()
        let content = try XCTUnwrap(settings.window?.contentView as? NSStackView)
        let popup = try XCTUnwrap(content.arrangedSubviews.compactMap { $0 as? NSStackView }
            .flatMap(\.arrangedSubviews).compactMap { $0 as? NSPopUpButton }
            .first { $0.itemTitles.contains("20% from Top") })
        XCTAssertEqual(popup.titleOfSelectedItem, "Middle of Window")
        popup.selectItem(withTitle: "20% from Top")
        XCTAssertTrue(popup.sendAction(popup.action, to: popup.target))
        XCTAssertEqual(Preferences().typewriterLinePosition, .topFifth)
        try assertLinePosition(view, fraction: 0.2)
        view.moveToEndOfDocument(nil)
        try assertLinePosition(view, fraction: 0.2)
        editor.window?.setFrameAutosaveName("")
        editor.window?.setContentSize(NSSize(width: 520, height: 381))
        try assertLinePosition(view, fraction: 0.2)
        popup.selectItem(withTitle: "Middle of Window")
        XCTAssertTrue(popup.sendAction(popup.action, to: popup.target))
        try assertLinePosition(view)
        XCTAssertFalse(doc.isDocumentEdited)
    }

    func testTypewriterFollowsSoftWrapAndLeavesManualScrollAlone() throws {
        let prior = Preferences.shared.typewriterLinePosition
        defer { Preferences.shared.typewriterLinePosition = prior }
        Preferences.shared.typewriterLinePosition = .middle
        let text = String(repeating: "a", count: 4000)
        let (doc, editor) = try openWindow(text)
        let (second, other) = try openWindow("Other")
        defer { doc.close(); second.close() }
        editor.window?.setFrameAutosaveName("")
        editor.window?.setContentSize(NSSize(width: 640, height: 480))
        editor.window?.layoutIfNeeded()
        let view = editor.textView
        let manager = try XCTUnwrap(view.layoutManager)
        let clip = try XCTUnwrap(view.enclosingScrollView?.contentView)
        editor.toggleTypewriterScrolling(nil)
        try assertLinePosition(view)
        XCTAssertFalse(other.typewriterScrolling)
        var glyphs = NSRange()
        _ = manager.lineFragmentRect(forGlyphAt: 0, effectiveRange: &glyphs)
        let wrap = NSRange(location: NSMaxRange(glyphs), length: 0)
        for affinity in [NSSelectionAffinity.upstream, .downstream] {
            view.setSelectedRange(wrap, affinity: affinity, stillSelecting: false)
            try assertLinePosition(view)
        }
        view.scroll(NSPoint(x: 0, y: 240))
        settleLayout()
        XCTAssertEqual(clip.bounds.minY, 240, accuracy: 1)
        view.setSelectedRange(NSRange(location: 30, length: 15))
        settleLayout()
        XCTAssertEqual(clip.bounds.minY, 240, accuracy: 1)
        view.setSelectedRange(NSRange(location: 900, length: 0))
        try assertLinePosition(view)
        editor.toggleWrap(nil)
        settleLayout()
        view.scroll(NSPoint(x: 280, y: clip.bounds.minY))
        let x = clip.bounds.minX
        XCTAssertGreaterThan(x, 0)
        view.setSelectedRange(NSRange(location: 901, length: 0))
        try assertLinePosition(view)
        XCTAssertEqual(clip.bounds.minX, x, accuracy: 1)
        XCTAssertFalse(doc.isDocumentEdited)
        XCTAssertEqual(try doc.data(ofType: "public.plain-text"), Data(text.utf8))
    }

    func testTerminalPresetsAreLocalToEachWindow() throws {
        let sample = "ÆØÅ æøå 0O 1lI"
        let (first, editor) = try openWindow(sample)
        let (second, other) = try openWindow(sample)
        defer { first.close(); second.close() }
        let initialMode = editor.fontMode
        if other.fontMode != .monospaced { other.toggleFont(nil) }
        let configured = other.configuredFont
        let range = NSRange(location: 1, length: 3)
        editor.textView.setSelectedRange(range)
        let view = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "View")?.submenu)
        let menu = try XCTUnwrap(view.item(withTitle: "Terminal Font")?.submenu)
        for family in ["Glass TTY VT220", "Matrix Mono Raster", "VT323"] {
            let item = try XCTUnwrap(menu.items.first { $0.title.hasPrefix(family) })
            XCTAssertTrue(editor.textView.tryToPerform(try XCTUnwrap(item.action), with: item))
            let font = try XCTUnwrap(editor.textView.font)
            XCTAssertEqual(font.familyName, family)
            XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.monoSpace))
            XCTAssertTrue(sample.unicodeScalars.allSatisfy { font.coveredCharacterSet.contains($0) })
            XCTAssertEqual(editor.fontMode, .monospaced)
            XCTAssertTrue(editor.validateMenuItem(item))
            XCTAssertEqual(item.state, .on)
            XCTAssertEqual(other.textView.font, configured)
            editor.increaseTextZoom(nil)
            XCTAssertEqual(editor.textView.font?.familyName, family)
            XCTAssertGreaterThan(try XCTUnwrap(editor.textView.font).pointSize, font.pointSize)
            editor.resetTextZoom(nil)
        }
        editor.chooseTerminalFont(try XCTUnwrap(menu.item(withTitle: "Use Settings")))
        XCTAssertEqual(editor.textView.font, editor.configuredFont)
        XCTAssertEqual(editor.fontMode, initialMode)
        XCTAssertEqual(editor.textView.selectedRange(), range)
        XCTAssertFalse(first.isDocumentEdited)
        XCTAssertEqual(try first.data(ofType: "public.plain-text"), Data(sample.utf8))
    }

    func testTextZoomCommandsAndWindowIndependence() throws {
        let value = "Keep this selection\n"
        let (first, editor) = try openWindow(value)
        let (second, other) = try openWindow(value)
        defer { first.close(); second.close() }
        let menu = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "View")?.submenu)
        func perform(_ title: String, key: String) throws {
            let item = try XCTUnwrap(menu.item(withTitle: title))
            XCTAssertEqual(item.keyEquivalent, key)
            XCTAssertEqual(item.keyEquivalentModifierMask, [.command])
            let action = try XCTUnwrap(item.action)
            XCTAssertTrue(editor.textView.tryToPerform(action, with: item))
        }
        let range = NSRange(location: 5, length: 4)
        editor.textView.setSelectedRange(range)
        let base = editor.configuredFont.pointSize
        try perform("Zoom In", key: "+")
        XCTAssertEqual(try XCTUnwrap(editor.textView.font).pointSize, base * 1.1, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(other.textView.font).pointSize, base)
        try perform("Zoom Out", key: "-")
        XCTAssertEqual(editor.textZoom, 1)

        let item = try XCTUnwrap(editor.window?.toolbar?.items.first { $0.label == "Text Zoom" })
        let button = try XCTUnwrap(item.view as? NSPopUpButton)
        let preset = try XCTUnwrap(button.menu?.item(withTag: 150))
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(preset.action), to: preset.target, from: preset))
        XCTAssertEqual(button.title, "150%")
        editor.toggleFont(nil)
        let alternate = editor.configuredFont.pointSize
        XCTAssertEqual(try XCTUnwrap(editor.textView.font).pointSize, alternate * 1.5, accuracy: 0.01)
        let printed = try XCTUnwrap(try first.printOperation(withSettings: [:]).view as? NSTextView)
        XCTAssertEqual(printed.font?.pointSize, alternate)
        try perform("Actual Size", key: "0")
        XCTAssertEqual(editor.textView.font?.pointSize, alternate)
        XCTAssertEqual(button.title, "100%")
        XCTAssertEqual(editor.textView.selectedRange(), range)
        XCTAssertEqual(try first.data(ofType: "public.plain-text"), Data(value.utf8))
        XCTAssertFalse(first.isDocumentEdited)
    }

    func testPinchZoomInBothFontModes() throws {
        // Replay the cumulative values that the trackpad recognizer delivers to its action.
        final class Pinch: NSMagnificationGestureRecognizer {
            var sampleState: NSGestureRecognizer.State = .possible
            override var state: NSGestureRecognizer.State {
                get { sampleState }
                set { sampleState = newValue }
            }
            override func location(in view: NSView?) -> NSPoint { NSPoint(x: 80, y: 30) }
        }
        let (document, editor) = try openWindow("Text under the trackpad gesture")
        defer { document.close() }
        let installed = try XCTUnwrap(editor.window?.contentView?.gestureRecognizers.compactMap { $0 as? NSMagnificationGestureRecognizer }.first)
        let action = try XCTUnwrap(installed.action)
        let pinch = Pinch(target: nil, action: nil)
        func send(_ state: NSGestureRecognizer.State, _ amount: CGFloat) {
            pinch.sampleState = state
            pinch.magnification = amount
            XCTAssertTrue(NSApp.sendAction(action, to: installed.target, from: pinch))
        }
        for mode in FontMode.allCases {
            if editor.fontMode != mode { editor.toggleFont(nil) }
            editor.resetTextZoom(nil)
            send(.began, 0)
            send(.changed, 0.20)
            send(.changed, 0.50)
            send(.ended, 0.50)
            XCTAssertEqual(editor.textZoom, 1.50, accuracy: 0.0001)
            let base = editor.configuredFont.pointSize
            XCTAssertEqual(try XCTUnwrap(editor.textView.font).pointSize, base * 1.5, accuracy: 0.01)
            send(.began, 0)
            send(.changed, -0.5)
            send(.ended, -0.5)
            XCTAssertEqual(editor.textZoom, 0.75, accuracy: 0.0001)
            send(.began, 0)
            send(.changed, 8)
            XCTAssertEqual(editor.textZoom, 4)
            send(.cancelled, 0)
            XCTAssertEqual(editor.textZoom, 0.75, accuracy: 0.0001)
            send(.began, 0)
            send(.ended, -0.95)
            XCTAssertEqual(editor.textZoom, 0.5)
        }
        XCTAssertFalse(document.isDocumentEdited)
    }

    func testThemeFontSettingsAndPreviews() throws {
        let suite = "Edit.Tests.Fonts." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = Preferences(defaults: defaults)
        XCTAssertEqual(prefs.defaultMode(dark: false), .monospaced)
        XCTAssertEqual(prefs.defaultMode(dark: true), .monospaced)
        XCTAssertEqual(prefs.font(.monospaced, dark: false).fontName, "Courier")
        XCTAssertEqual(prefs.font(.monospaced, dark: true).fontName, "Glass_TTY_VT220")
        XCTAssertEqual(prefs.font(.proportional, dark: false).familyName, "American Typewriter")
        defaults.set("HoeflerText-Regular", forKey: "proportionalName")
        defaults.set(17, forKey: "proportionalSize")
        let old = try XCTUnwrap(NSFont(name: "HoeflerText-Regular", size: 17))
        XCTAssertEqual(prefs.font(.proportional, dark: false), old)
        XCTAssertEqual(prefs.font(.proportional, dark: true), old)

        let settings = SettingsController(preferences: prefs)
        let window = try XCTUnwrap(settings.window)
        settings.showWindow(nil)
        defer { window.close() }
        settleLayout()
        let content = try XCTUnwrap(window.contentView)
        func find(_ name: String, in view: NSView) -> NSView? {
            if view.accessibilityLabel() == name { return view }
            for child in view.subviews {
                if let found = find(name, in: child) { return found }
            }
            return nil
        }
        let light = try XCTUnwrap(find("Light font preview", in: content) as? NSTextField)
        let dark = try XCTUnwrap(find("Dark font preview", in: content) as? NSTextField)
        XCTAssertEqual(light.font?.fontName, "Courier")
        XCTAssertEqual(dark.font?.fontName, "Glass_TTY_VT220")
        let control = try XCTUnwrap(find("Light default font", in: content) as? NSSegmentedControl)
        control.selectedSegment = 1
        XCTAssertTrue(control.sendAction(control.action, to: control.target))
        XCTAssertEqual(light.font, old)
        let family = try XCTUnwrap(find("Light font family", in: content) as? NSPopUpButton)
        family.selectItem(withTitle: "American Typewriter")
        XCTAssertTrue(family.sendAction(family.action, to: family.target))
        XCTAssertEqual(light.font?.familyName, "American Typewriter")
        let size = try XCTUnwrap(find("Light font size in points", in: content) as? NSComboBox)
        size.doubleValue = 21
        XCTAssertTrue(size.sendAction(size.action, to: size.target))
        let saved = Preferences(defaults: defaults)
        XCTAssertEqual(saved.defaultMode(dark: false), .proportional)
        XCTAssertEqual(saved.font(.proportional, dark: false).familyName, "American Typewriter")
        XCTAssertEqual(saved.font(.proportional, dark: false).pointSize, 21)
        XCTAssertEqual(saved.font(.proportional, dark: true), old)
        XCTAssertEqual(saved.defaultMode(dark: true), .monospaced)
        XCTAssertEqual(dark.font?.fontName, "Glass_TTY_VT220")
        let reset = try XCTUnwrap(find("Restore light fonts and colors", in: content) as? NSButton)
        reset.performClick(nil)
        XCTAssertEqual(saved.defaultMode(dark: false), .monospaced)
        XCTAssertEqual(light.font?.fontName, "Courier")
        XCTAssertEqual(saved.font(.proportional, dark: false).familyName, "American Typewriter")
        XCTAssertEqual(saved.font(.proportional, dark: false).pointSize, 16)
        XCTAssertEqual(saved.font(.proportional, dark: true), old)
    }

    func testThemeSwitchKeepsTerminalPresetLocalAndFollowsSystemAppearance() throws {
        let prefs = Preferences.shared
        let prior = prefs.theme
        defer { prefs.theme = prior }
        prefs.theme = .light
        let (doc, editor) = try openWindow("A light page and a dark terminal.")
        defer { doc.close() }
        let selection = NSRange(location: 2, length: 5)
        editor.textView.setSelectedRange(selection)
        let lightFont = prefs.font(prefs.defaultMode(dark: false), dark: false)
        XCTAssertEqual(editor.textView.font, lightFont)
        prefs.theme = .dark
        XCTAssertEqual(editor.textView.font, prefs.font(prefs.defaultMode(dark: true), dark: true))
        let preset = NSMenuItem()
        preset.representedObject = try XCTUnwrap(TerminalFonts.presets.first { $0.familyName == "VT323" })
        editor.chooseTerminalFont(preset)
        XCTAssertEqual(editor.textView.font?.familyName, "VT323")
        prefs.theme = .light
        XCTAssertEqual(editor.textView.font, lightFont)
        XCTAssertTrue(editor.validateMenuItem(preset))
        XCTAssertEqual(preset.state, .off)
        prefs.theme = .system
        editor.window?.appearance = NSAppearance(named: .darkAqua)
        settleLayout()
        XCTAssertEqual(editor.textView.font?.familyName, "VT323")
        editor.window?.appearance = NSAppearance(named: .aqua)
        settleLayout()
        XCTAssertEqual(editor.textView.font, lightFont)
        XCTAssertEqual(editor.textView.selectedRange(), selection)
        XCTAssertFalse(doc.isDocumentEdited)
    }

    func testDarkThemeAmberDefaultsAndOverrides() throws {
        let suite = "Edit.Tests.Palette." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = Preferences(defaults: defaults)
        let amber = NSColor(srgbRed: 1, green: 184 / 255.0, blue: 76 / 255.0, alpha: 1)
        let background = NSColor(srgbRed: 18 / 255.0, green: 14 / 255.0, blue: 9 / 255.0, alpha: 1)
        let lightText = prefs.color(dark: false, background: false)
        XCTAssertEqual(prefs.color(dark: true, background: false), amber)
        XCTAssertEqual(prefs.color(dark: true, background: true), background)
        let custom = NSColor(srgbRed: 0.4, green: 1, blue: 0.45, alpha: 1)
        prefs.setColor(custom, dark: true, background: false)
        XCTAssertEqual(prefs.color(dark: true, background: false), custom)
        prefs.resetColors(dark: true)
        XCTAssertEqual(prefs.color(dark: true, background: false), amber)
        XCTAssertEqual(prefs.color(dark: false, background: false), lightText)
    }

    func testBlockUsesVisualWidthAcrossDifferentGlyphs() throws {
        let lines = ["A|WWWWWWWW", "A|" + String(repeating: "i", count: 32), "A|WWWWWWWW"]
        let value = lines.joined(separator: "\n")
        let (doc, editor) = try openWindow(value)
        defer { doc.close() }
        let view = editor.textView
        let last = (value as NSString).range(of: "A|", options: .backwards).location + 6
        for mode in [FontMode.proportional, .monospaced] {
            if editor.fontMode != mode { editor.toggleFont(nil) }
            view.setSelectedRange(NSRange(location: 0, length: 0))
            try optionDrag(in: view, from: 2, to: last)
            let selected = view.selectedRanges.map { (value as NSString).substring(with: $0.rangeValue) }
            XCTAssertEqual(selected.count, 3)
            guard selected.count == 3 else { return }
            XCTAssertEqual(selected[0], "WWWW")
            XCTAssertEqual(selected[2], "WWWW")
            XCTAssertTrue(selected[1].allSatisfy { $0 == "i" })
            if mode == .monospaced { XCTAssertEqual(selected[1].count, 4) }
            else { XCTAssertGreaterThan(selected[1].count, 4) }
        }
    }

    func testWrappingAndFullWidth() throws {
        let value = String(repeating: "one two three ", count: 30)
        let (doc, editor) = try openWindow(value)
        defer { doc.close() }
        let tv = editor.textView
        let scroll = try XCTUnwrap(tv.enclosingScrollView)
        let manager = try XCTUnwrap(tv.layoutManager)
        let container = try XCTUnwrap(tv.textContainer)
        func lineCount() -> Int {
            manager.ensureLayout(for: container)
            var count = 0
            manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: container)) { _, _, _, _, _ in count += 1 }
            return count
        }
        let window = try XCTUnwrap(editor.window)
        window.setFrameAutosaveName("")
        let canvas = try XCTUnwrap(window.contentView)
        let toolbarItem = try XCTUnwrap(window.toolbar?.items.first { $0.label == "Text Width" })
        XCTAssertFalse(toolbarItem.isEnabled)
        let screenWidth = try XCTUnwrap(window.screen).visibleFrame.width
        let narrowWidth: CGFloat = 128
        XCTAssertTrue(window.styleMask.contains(.resizable))
        XCTAssertLessThanOrEqual(window.minSize.width, narrowWidth)
        XCTAssertLessThanOrEqual(canvas.fittingSize.width, narrowWidth)
        XCTAssertGreaterThanOrEqual(window.maxSize.width, screenWidth)
        var counts: [Int] = []
        for width in [narrowWidth, screenWidth, narrowWidth] {
            window.setContentSize(NSSize(width: width, height: 480))
            window.layoutIfNeeded()
            XCTAssertEqual(window.frame.width, width, accuracy: 1)
            XCTAssertEqual(canvas.bounds.width, width, accuracy: 1)
            XCTAssertEqual(scroll.frame.width, canvas.bounds.width, accuracy: 1)
            XCTAssertEqual(tv.frame.width, scroll.contentSize.width, accuracy: 1)
            counts.append(lineCount())
        }
        XCTAssertGreaterThan(counts[0], counts[1])
        XCTAssertEqual(counts[0], counts[2])
        XCTAssertGreaterThan(lineCount(), 1)
        editor.toggleWrap(nil)
        XCTAssertEqual(lineCount(), 1)
        XCTAssertGreaterThan(tv.frame.width, scroll.contentSize.width)
        editor.toggleFullWidth(nil)
        XCTAssertEqual(scroll.frame.width, try XCTUnwrap(editor.window?.contentView?.bounds.width), accuracy: 1)
        editor.toggleWrap(nil)
        XCTAssertGreaterThan(lineCount(), 1)
        XCTAssertEqual(tv.string, value)
        XCTAssertFalse(doc.isDocumentEdited)
    }

    func testWidthAcrossNativeFullScreenTransitions() async throws {
        let (doc, editor) = try openWindow("Keep this selection when the window changes size.")
        defer { doc.close() }
        let window = try XCTUnwrap(editor.window)
        let canvas = try XCTUnwrap(window.contentView)
        let scroll = try XCTUnwrap(editor.textView.enclosingScrollView)
        let item = try XCTUnwrap(window.toolbar?.items.first { $0.label == "Text Width" })
        let menu = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "View")?.submenu?.item(withTitle: "Text Width")?.submenu)
        let selection = NSRange(location: 5, length: 4)
        editor.textView.setSelectedRange(selection)

        func toggle(_ entering: Bool) async {
            let name = entering ? NSWindow.didEnterFullScreenNotification : NSWindow.didExitFullScreenNotification
            let transition = expectation(forNotification: name, object: window)
            window.toggleFullScreen(nil)
            await fulfillment(of: [transition], timeout: 10)
            canvas.layoutSubtreeIfNeeded()
            XCTAssertEqual(window.styleMask.contains(.fullScreen), entering)
            XCTAssertEqual(item.isEnabled, entering)
        }

        await toggle(true)
        XCTAssertEqual(scroll.frame.width, editor.columnWidth, accuracy: 1)
        XCTAssertTrue(menu.items.allSatisfy(editor.validateMenuItem))
        editor.narrower(nil)
        let chosen = editor.columnWidth
        XCTAssertEqual(chosen, 632)
        XCTAssertEqual(scroll.frame.width, chosen, accuracy: 1)
        XCTAssertEqual(scroll.frame.midX, canvas.bounds.midX, accuracy: 1)
        editor.toggleFullWidth(nil)
        XCTAssertEqual(scroll.frame.width, canvas.bounds.width, accuracy: 1)
        editor.toggleFullWidth(nil)
        XCTAssertEqual(scroll.frame.width, chosen, accuracy: 1)

        await toggle(false)
        XCTAssertEqual(scroll.frame.width, canvas.bounds.width, accuracy: 1)
        XCTAssertLessThanOrEqual(canvas.fittingSize.width, 128)
        XCTAssertFalse(menu.items.contains(where: editor.validateMenuItem))
        editor.narrower(nil)
        editor.toggleFullWidth(nil)
        XCTAssertEqual(editor.columnWidth, chosen)
        XCTAssertFalse(editor.fullWidth)

        await toggle(true)
        XCTAssertEqual(scroll.frame.width, chosen, accuracy: 1)
        await toggle(false)
        XCTAssertEqual(editor.textView.selectedRange(), selection)
        XCTAssertFalse(doc.isDocumentEdited)
    }

    func testWindowIndependenceAndViewCommands() throws {
        let (one, a) = try openWindow("One selected word\n")
        let (two, b) = try openWindow("Two\n")
        defer { one.close(); two.close() }
        a.window?.makeKeyAndOrderFront(nil)
        a.window?.makeFirstResponder(a.textView)
        a.textView.setSelectedRange(NSRange(location: 4, length: 8))
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        let initialMode = b.fontMode
        for action in ["toggleFont:", "narrower:", "toggleWrap:"] {
            XCTAssertTrue(a.window?.firstResponder?.tryToPerform(NSSelectorFromString(action), with: nil) == true, action)
        }
        XCTAssertEqual(a.fontMode, initialMode.other)
        XCTAssertEqual(a.columnWidth, b.columnWidth)
        XCTAssertFalse(a.wrapsLines)
        XCTAssertEqual(b.fontMode, initialMode)
        XCTAssertEqual(b.columnWidth, 680)
        XCTAssertTrue(b.wrapsLines)
        XCTAssertEqual(a.textView.selectedRange(), NSRange(location: 4, length: 8))
        XCTAssertFalse(one.isDocumentEdited)
        XCTAssertEqual(try one.data(ofType: "public.plain-text"), Data("One selected word\n".utf8))
        let prior = Preferences.shared.theme
        defer { Preferences.shared.theme = prior }
        Preferences.shared.theme = .dark
        XCTAssertEqual(a.textView.backgroundColor, Preferences.shared.color(dark: true, background: true))
        XCTAssertEqual(a.textView.backgroundColor, b.textView.backgroundColor)
        XCTAssertFalse(one.isDocumentEdited)
        let manager = try XCTUnwrap(one.undoManager)
        manager.groupsByEvent = false
        manager.beginUndoGrouping()
        a.textView.insertText("changed", replacementRange: a.textView.selectedRange())
        a.textView.breakUndoCoalescing()
        manager.endUndoGrouping()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.06))
        XCTAssertTrue(one.isDocumentEdited)
        XCTAssertFalse(two.isDocumentEdited)
    }

    func testFileRoundTrips() throws {
        let sample = "Æble 🍎\r\nØ\rÅ\nEnd"
        let cases: [(String.Encoding, [UInt8])] = [(.utf8, []), (.utf8, [239,187,191]),
            (.utf16BigEndian, [254,255]), (.utf16LittleEndian, [255,254]),
            (.utf32LittleEndian, [255,254,0,0]), (.utf32BigEndian, [0,0,254,255])]
        for (enc, signature) in cases {
            let data = Data(signature) + (try XCTUnwrap(sample.data(using: enc)))
            let doc = PlainTextDocument()
            try doc.read(from: data, ofType: "public.plain-text")
            doc.makeWindowControllers()
            defer { doc.close() }
            let editor = try XCTUnwrap(doc.windowControllers.first as? EditorWindowController)
            XCTAssertEqual(editor.textView.string, sample)
            XCTAssertEqual(try doc.data(ofType: "public.plain-text"), data)
            editor.textView.setSelectedRange(NSRange(location: (sample as NSString).length, length: 0))
            editor.textView.insertNewline(nil)
            XCTAssertEqual(doc.file.text, sample + "\r\n")
            XCTAssertEqual(try doc.data(ofType: "public.plain-text"), data + (try XCTUnwrap("\r\n".data(using: enc))))
        }
        let bytes = Data([0xC6, 0x0D, 0x0A])
        var legacy = try PlainTextFile.decode(bytes) { _ in .windowsCP1252 }
        XCTAssertEqual(try legacy.data(), bytes)
        legacy.text += "🍎"
        XCTAssertThrowsError(try legacy.data())
        XCTAssertThrowsError(try PlainTextFile.decode(Data([0,1,2,3,4,0])) { _ in .utf8 })
    }

    func testOpenAndSaveUnknownExtension() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("notes.example")
        try Data("start\r\n".utf8).write(to: url)
        let (opened, _) = try await NSDocumentController.shared.openDocument(withContentsOf: url, display: true)
        let doc = try XCTUnwrap(opened as? PlainTextDocument)
        defer { doc.close() }
        let editor = try XCTUnwrap(doc.windowControllers.first as? EditorWindowController)
        let manager = try XCTUnwrap(doc.undoManager)
        manager.groupsByEvent = false
        manager.beginUndoGrouping()
        editor.textView.insertText("new ", replacementRange: NSRange(location: 0, length: 0))
        editor.textView.breakUndoCoalescing()
        manager.endUndoGrouping()
        try await doc.save(to: url, ofType: "public.plain-text", for: .saveOperation)
        XCTAssertEqual(try Data(contentsOf: url), Data("new start\r\n".utf8))
        manager.beginUndoGrouping()
        editor.textView.insertText("!", replacementRange: NSRange(location: 9, length: 0))
        editor.textView.breakUndoCoalescing()
        manager.endUndoGrouping()
        XCTAssertTrue(doc.hasUnautosavedChanges)
        try await doc.autosave(withImplicitCancellability: false)
        XCTAssertEqual(try Data(contentsOf: url), Data("new start!\r\n".utf8))
        // Document Versions creates its snapshots asynchronously.
        var versions = [NSFileVersion]()
        for _ in 0..<40 {
            versions = NSFileVersion.otherVersionsOfItem(at: url) ?? []
            if !versions.isEmpty { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertFalse(versions.isEmpty, "A previous save should be available in version history")
        XCTAssertTrue(PlainTextDocument.autosavesInPlace)
        XCTAssertTrue(PlainTextDocument.preservesVersions)
    }
}
