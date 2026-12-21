import AppKit

private final class EditMenuBar: NSMenu {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Shift-Period can produce ":" or ">" depending on the keyboard layout.
        if let editor = (event.window ?? NSApp.keyWindow)?.firstResponder as? EditorTextView,
           editor.handleSelectionShortcut(event) { return true }
        if super.performKeyEquivalent(with: event) { return true }
        // The shifted character on the 7 key varies with the keyboard layout.
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control, .function])
        guard event.type == .keyDown, modifiers == [.command, .shift],
              event.characters(byApplyingModifiers: []) == "7", let help = NSApp.helpMenu,
              let item = items.first(where: { $0.submenu === help }) else { return false }
        item.accessibilityPerformPress()
        return true
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var documents: DocumentController!
    private var settings: SettingsController?
    private let recent = NSMenu(title: "Open Recent")

    func applicationWillFinishLaunching(_ notification: Notification) {
        TerminalFonts.register()
        KeyboardPlayer.shared.prepare(Preferences.shared.keyboardSound)
        documents = DocumentController()
        installMenus()
    }
    func applicationDidFinishLaunching(_ notification: Notification) { NSApp.activate(ignoringOtherApps: true) }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    @objc private func showSettings(_ sender: Any?) {
        if settings == nil { settings = SettingsController() }
        settings?.showWindow(nil)
        settings?.window?.makeKeyAndOrderFront(nil)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === recent else { return }
        menu.removeAllItems()
        for url in documents.recentDocumentURLs {
            let item = menu.addItem(withTitle: url.lastPathComponent, action: #selector(openRecent(_:)), keyEquivalent: "")
            item.representedObject = url
            item.toolTip = url.path
            item.target = self
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        let clear = menu.addItem(withTitle: "Clear Menu", action: #selector(NSDocumentController.clearRecentDocuments(_:)), keyEquivalent: "")
        clear.target = documents
    }

    @objc private func openRecent(_ item: NSMenuItem) {
        guard let url = item.representedObject as? URL else { return }
        documents.openDocument(withContentsOf: url, display: true) { _, _, error in
            if let error { NSApp.presentError(error) }
        }
    }

    private func installMenus() {
        let bar = EditMenuBar()
        func submenu(_ title: String, in parent: NSMenu) -> NSMenu {
            let item = parent.addItem(withTitle: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            item.submenu = menu
            return menu
        }
        typealias Flags = NSEvent.ModifierFlags
        @discardableResult
        func add(_ menu: NSMenu, _ title: String, _ action: String, _ key: String = "",
                 _ flags: Flags = [.command], target: AnyObject? = nil) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key)
            item.keyEquivalentModifierMask = flags
            item.target = target
            return item
        }
        let app = submenu("Edit", in: bar)
        add(app, "About Edit", "orderFrontStandardAboutPanel:")
        app.addItem(.separator())
        add(app, "Settings…", "showSettings:", ",", target: self)
        app.addItem(.separator())
        NSApp.servicesMenu = submenu("Services", in: app)
        app.addItem(.separator())
        add(app, "Hide Edit", "hide:", "h")
        add(app, "Hide Others", "hideOtherApplications:", "h", [.option, .command])
        add(app, "Show All", "unhideAllApplications:")
        app.addItem(.separator())
        add(app, "Quit Edit", "terminate:", "q")

        let file = submenu("File", in: bar)
        add(file, "New", "newDocument:", "n", target: documents)
        add(file, "Open…", "openDocument:", "o", target: documents)
        file.addItem(withTitle: "Open Recent", action: nil, keyEquivalent: "").submenu = recent
        recent.delegate = self
        file.addItem(.separator())
        add(file, "Close", "performClose:", "w")
        add(file, "Save…", "saveDocument:", "s")
        add(file, "Duplicate", "duplicateDocument:", "s", [.shift, .command])
        let saveAs = add(file, "Save As…", "saveDocumentAs:", "s", [.shift, .command, .option])
        saveAs.isAlternate = true
        add(file, "Save a UTF-8 Copy…", "saveUTF8Copy:")
        add(file, "Rename…", "renameDocument:")
        add(file, "Move To…", "moveDocument:")
        let revert = submenu("Revert To", in: file)
        add(revert, "Last Saved", "revertDocumentToSaved:")
        add(revert, "Browse All Versions…", "browseDocumentVersions:")
        file.addItem(.separator())
        add(file, "Page Setup…", "runPageLayout:", "p", [.shift, .command])
        add(file, "Print…", "printDocument:", "p")

        let edit = submenu("Edit", in: bar)
        add(edit, "Undo", "undo:", "z")
        add(edit, "Redo", "redo:", "z", [.shift, .command])
        edit.addItem(.separator())
        add(edit, "Cut", "cut:", "x")
        add(edit, "Copy", "copy:", "c")
        add(edit, "Paste", "paste:", "v")
        add(edit, "Delete", "delete:")
        add(edit, "Select All", "selectAll:", "a")
        add(edit, "Expand Selection", "expandSelection:", ".", [.control])
        add(edit, "Shrink Selection", "shrinkSelection:", ".", [.control, .shift])
        edit.addItem(.separator())
        let find = submenu("Find", in: edit)
        func findItem(_ title: String, _ action: NSTextFinder.Action, _ key: String, _ flags: Flags = [.command]) {
            add(find, title, "performTextFinderAction:", key, flags).tag = action.rawValue
        }
        findItem("Find…", .showFindInterface, "f")
        findItem("Find and Replace…", .showReplaceInterface, "f", [.option, .command])
        findItem("Find Next", .nextMatch, "g")
        findItem("Find Previous", .previousMatch, "g", [.shift, .command])
        add(find, "Use Selection for Find", "performFindPanelAction:", "e").tag = Int(NSFindPanelAction.setFindString.rawValue)
        add(find, "Jump to Selection", "centerSelectionInVisibleArea:", "j")
        let spelling = submenu("Spelling and Grammar", in: edit)
        add(spelling, "Show Spelling and Grammar", "showGuessPanel:", ":", [.command])
        add(spelling, "Check Document Now", "checkSpelling:", ";")
        add(spelling, "Check Spelling While Typing", "toggleContinuousSpellChecking:")
        add(spelling, "Check Grammar With Spelling", "toggleGrammarChecking:")
        add(spelling, "Correct Spelling Automatically", "toggleAutomaticSpellingCorrection:")
        let substitutions = submenu("Substitutions", in: edit)
        add(substitutions, "Smart Quotes", "toggleAutomaticQuoteSubstitution:")
        add(substitutions, "Smart Dashes", "toggleAutomaticDashSubstitution:")
        add(substitutions, "Text Replacement", "toggleAutomaticTextReplacement:")
        let speech = submenu("Speech", in: edit)
        add(speech, "Start Speaking", "startSpeaking:")
        add(speech, "Stop Speaking", "stopSpeaking:")

        let view = submenu("View", in: bar)
        add(view, "Use Monospaced Font", "toggleFont:", "m", [.shift, .command])
        let terminal = submenu("Terminal Font", in: view)
        add(terminal, "Use Settings", "chooseTerminalFont:")
        terminal.addItem(.separator())
        for font in TerminalFonts.presets {
            let label = "\(font.familyName ?? font.fontName) (\(Int(font.pointSize)) pt)"
            add(terminal, label, "chooseTerminalFont:").representedObject = font
        }
        add(view, "Zoom In", "increaseTextZoom:", "+")
        let equalKey = add(view, "Zoom In", "increaseTextZoom:", "=")
        equalKey.isHidden = true
        equalKey.allowsKeyEquivalentWhenHidden = true
        add(view, "Zoom Out", "decreaseTextZoom:", "-")
        add(view, "Actual Size", "resetTextZoom:", "0")
        view.addItem(.separator())
        let theme = submenu("Editor Theme", in: view)
        for option in EditorTheme.allCases { add(theme, option.title, "chooseTheme:").representedObject = option.rawValue }
        add(theme, "Cycle Theme", "cycleTheme:", "l", [.shift, .command])
        let width = submenu("Text Width", in: view)
        add(width, "Adjust Width…", "showWidth:")
        add(width, "Narrower", "narrower:", ",", [.option, .command])
        add(width, "Wider", "wider:", ".", [.option, .command])
        add(width, "Use Full Width", "toggleFullWidth:")
        add(view, "Wrap Lines", "toggleWrap:", "w", [.control, .command])
        add(view, "Typewriter Scrolling", "toggleTypewriterScrolling:")
        view.addItem(.separator())
        add(view, "Show Toolbar", "toggleToolbarShown:", "t", [.option, .command])
        add(view, "Customize Toolbar…", "runToolbarCustomizationPalette:")
        add(view, "Enter Full Screen", "toggleFullScreen:", "f", [.control, .command])

        let bookmarks = submenu("Bookmarks", in: bar)
        add(bookmarks, "Toggle Bookmark", "toggleBookmark:", "b")
        bookmarks.addItem(.separator())
        add(bookmarks, "Find Bookmarks…", "findBookmarks:")
        add(bookmarks, "Next Bookmark", "nextBookmark:", "k")
        add(bookmarks, "Previous Bookmark", "previousBookmark:", "k", [.command, .shift])

        let window = submenu("Window", in: bar)
        add(window, "Minimize", "performMiniaturize:", "m")
        add(window, "Zoom", "performZoom:")
        window.addItem(.separator())
        add(window, "Show Previous Tab", "selectPreviousTab:", "\t", [.control, .shift])
        add(window, "Show Next Tab", "selectNextTab:", "\t", [.control])
        add(window, "Move Tab to New Window", "moveTabToNewWindow:")
        add(window, "Merge All Windows", "mergeAllWindows:")
        window.addItem(.separator())
        add(window, "Bring All to Front", "arrangeInFront:")
        NSApp.windowsMenu = window
        let help = submenu("Help", in: bar)
        NSApp.mainMenu = bar
        NSApp.helpMenu = help
    }
}
