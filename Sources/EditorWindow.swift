import AppKit

final class EditorTextView: NSTextView {
    var newline = "\n"
    private var selectionSteps: [NSRange] = []

    fileprivate func resetSelectionSteps() { selectionSteps.removeAll() }

    @objc func expandSelection(_ sender: Any?) { stepSelection(by: 1) }
    @objc func shrinkSelection(_ sender: Any?) { stepSelection(by: -1) }

    private func stepSelection(by direction: Int) {
        guard !hasMarkedText(), !trackingSelection, selectedRanges.count == 1 else { return }
        let current = selectedRange()
        var steps = selectionSteps
        if steps.isEmpty && direction > 0 {
            steps = SelectionExpansion.steps(in: string as NSString, from: current)
        }
        guard let index = steps.firstIndex(of: current), steps.indices.contains(index + direction) else { return }
        let next = steps[index + direction]
        setSelectedRange(next)
        // Setting the selection synchronously sends the same delegate callback as a manual change.
        selectionSteps = steps
        scrollRangeToVisible(next)
    }

    func handleSelectionShortcut(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control, .function])
        guard event.type == .keyDown, flags == [.control] || flags == [.control, .shift],
              event.characters(byApplyingModifiers: []) == "." else { return false }
        stepSelection(by: flags.contains(.shift) ? -1 : 1)
        return true
    }

    private(set) var trackingSelection = false

    override func mouseDown(with event: NSEvent) {
        trackingSelection = true
        super.mouseDown(with: event)
        trackingSelection = false
        (delegate as? EditorWindowController)?.scheduleTypewriterScroll()
    }

    override func keyDown(with event: NSEvent) {
        if handleSelectionShortcut(event) { return }
        let prefs = Preferences.shared
        if isEditable, let sample = prefs.keyboardSound.sample(for: event) {
            KeyboardPlayer.shared.play(sample, volume: prefs.keyboardVolume)
        }
        super.keyDown(with: event)
    }

    override func insertNewline(_ sender: Any?) {
        if newline == "\n" {
            super.insertNewline(sender)
        } else {
            insertText(newline, replacementRange: NSRange(location: NSNotFound, length: 0))
        }
    }
}

private final class CanvasView: NSView {
    var fill = NSColor.textBackgroundColor { didSet { needsDisplay = true } }
    var appearanceChanged: (() -> Void)?
    override func draw(_ dirtyRect: NSRect) { fill.setFill(); dirtyRect.fill() }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        appearanceChanged?()
    }
}

final class EditorWindowController: NSWindowController, NSTextViewDelegate, NSToolbarDelegate, NSMenuItemValidation {
    static let minimumWidth = 320.0
    static let maximumWidth = 1200.0
    private static let zoomSteps: [CGFloat] = [0.5, 0.75, 0.9, 1, 1.1, 1.25, 1.5, 2, 3, 4]
    private(set) var textZoom: CGFloat = 1
    private var pinchStartZoom: CGFloat = 1
    private var usesDarkTheme: Bool { preferences.theme.isDark(in: canvas.effectiveAppearance) }
    private var modeOverrides: [Bool: FontMode] = [:]
    private var terminalFonts: [Bool: NSFont] = [:]
    var fontMode: FontMode { modeOverrides[usesDarkTheme] ?? preferences.defaultMode(dark: usesDarkTheme) }
    var configuredFont: NSFont { preferences.font(fontMode, dark: usesDarkTheme) }
    private(set) var columnWidth = 680.0
    private(set) var fullWidth = false
    private(set) var wrapsLines = true
    private(set) var typewriterScrolling = false
    private var typewriterScrollPending = false
    private var loadingDocument = false
    private static let normalInset: CGFloat = 22

    private let canvas = CanvasView()
    private let scroll = NSScrollView()
    private let storage: NSTextStorage
    let textView: EditorTextView
    private var widthConstraint: NSLayoutConstraint!
    private var fillConstraint: NSLayoutConstraint!
    private let widthPopover = NSPopover()
    private let slider = NSSlider()
    private let widthLabel = NSTextField(labelWithString: "")
    private let fullWidthCheck = NSButton(checkboxWithTitle: "Use Full Width", target: nil, action: nil)
    private var fontItem: NSToolbarItem?
    private var themeItem: NSToolbarItem?
    private var widthItem: NSToolbarItem?
    private var zoomButton: NSPopUpButton?
    private let preferences = Preferences.shared
    private var textDocument: PlainTextDocument? { document as? PlainTextDocument }
    private var isFullScreen: Bool { window?.styleMask.contains(.fullScreen) == true }

    init() {
        storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 640, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        textView = EditorTextView(frame: NSRect(x: 0, y: 0, width: 640, height: 480), textContainer: container)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 620),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.contentMinSize = NSSize(width: 0, height: 220)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.tabbingIdentifier = "Edit.Document"
        window.tabbingMode = .automatic
        window.toolbarStyle = .unified
        window.setFrameAutosaveName("Edit.DocumentWindow")
        if UserDefaults.standard.object(forKey: "NSWindow Frame Edit.DocumentWindow") == nil { window.center() }
        window.contentView = canvas
        canvas.addGestureRecognizer(NSMagnificationGestureRecognizer(target: self, action: #selector(pinchZoom(_:))))
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        canvas.addSubview(scroll)
        widthConstraint = scroll.widthAnchor.constraint(equalToConstant: columnWidth)
        widthConstraint.priority = .defaultHigh
        fillConstraint = scroll.widthAnchor.constraint(equalTo: canvas.widthAnchor)
        NSLayoutConstraint.activate([scroll.topAnchor.constraint(equalTo: canvas.safeAreaLayoutGuide.topAnchor),
                                     scroll.bottomAnchor.constraint(equalTo: canvas.bottomAnchor),
                                     scroll.centerXAnchor.constraint(equalTo: canvas.centerXAnchor),
                                     scroll.widthAnchor.constraint(lessThanOrEqualTo: canvas.widthAnchor), fillConstraint])

        textView.isRichText = false
        textView.importsGraphics = false
        textView.usesFontPanel = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.allowsUndo = true
        textView.usesAdaptiveColorMappingForDarkAppearance = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.isVerticallyResizable = true
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainerInset = NSSize(width: 18, height: Self.normalInset)
        textView.setAccessibilityLabel("Document text")
        textView.delegate = self
        scroll.documentView = textView
        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(viewportResized),
                                               name: NSView.frameDidChangeNotification, object: scroll.contentView)
        configureWrap()
        canvas.appearanceChanged = { [weak self] in self?.settingsChanged() }
        let toolbar = NSToolbar(identifier: "Edit.EditorToolbar")
        toolbar.delegate = self
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.initialFirstResponder = textView
        window.makeFirstResponder(textView)
        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged),
                                               name: Preferences.changed, object: nil)
        for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(updateWidthLayout), name: name, object: window)
        }
        refreshDisplay()
    }

    required init?(coder: NSCoder) { fatalError("Document windows are constructed by PlainTextDocument") }

    func loadDocument(_ document: PlainTextDocument, isReload: Bool = false) {
        textView.resetSelectionSteps()
        loadingDocument = true
        defer {
            loadingDocument = false
            if !isReload { scheduleTypewriterScroll() }
        }
        if isReload {
            updateText(from: document.file.text)
        } else {
            textView.string = document.file.text
            textView.setSelectedRange(NSRange(location: 0, length: 0))
        }
        textView.newline = document.file.newline
        textView.isEditable = !document.isInViewingMode
        refreshDisplay()
    }

    private func updateText(from text: String) {
        let current = storage.string
        guard !current.utf8.elementsEqual(text.utf8) else { return }

        // Compare scalars literally, including changes in Unicode normalization.
        var old = current.unicodeScalars[...]
        var new = text.unicodeScalars[...]
        while let first = old.first, first == new.first {
            old.removeFirst()
            new.removeFirst()
        }
        while let last = old.last, last == new.last {
            old.removeLast()
            new.removeLast()
        }
        let range = NSRange(old.startIndex..<old.endIndex, in: current)
        let replacement = String(new)
        let newEnd = range.location + replacement.utf16.count
        func updatedOffset(_ offset: Int) -> Int {
            if offset >= NSMaxRange(range) { return newEnd + (offset - NSMaxRange(range)) }
            return min(offset, newEnd)
        }
        let selections = textView.selectedRanges
        let affinity = textView.selectionAffinity
        keepingPlace(mapCharacter: updatedOffset) {
            storage.replaceCharacters(in: range, with: replacement)
            // TextKit tracks insertions and deletions. A replacement can collapse
            // even a selection in unchanged text between two external edits.
            guard range.length > 0, !replacement.isEmpty else { return }
            let updated = text as NSString
            func selectionOffset(_ offset: Int) -> Int {
                let position = updatedOffset(offset)
                guard position < updated.length else { return position }
                return updated.rangeOfComposedCharacterSequence(at: position).location
            }
            let mapped = selections.map { value in
                let range = value.rangeValue
                let start = selectionOffset(range.location)
                return NSValue(range: NSRange(location: start, length: selectionOffset(NSMaxRange(range)) - start))
            }
            let nonempty = mapped.filter { $0.rangeValue.length > 0 }
            let restored = nonempty.isEmpty ? Array(mapped.prefix(1)) : nonempty
            if textView.selectedRanges != restored {
                textView.setSelectedRanges(restored, affinity: affinity, stillSelecting: false)
            }
        }
    }

    func textDidChange(_ notification: Notification) {
        textView.resetSelectionSteps()
        textDocument?.file.text = textView.string
        scheduleTypewriterScroll()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        textView.resetSelectionSteps()
        scheduleTypewriterScroll()
    }
    func undoManager(for view: NSTextView) -> UndoManager? { textDocument?.undoManager }

    @objc func toggleTypewriterScrolling(_ sender: Any?) {
        typewriterScrolling.toggle()
        if typewriterScrolling { scheduleTypewriterScroll() }
        else { setVerticalInset(Self.normalInset) }
        window?.invalidateRestorableState()
    }

    @objc private func viewportResized() { scheduleTypewriterScroll() }

    // Defer until AppKit finishes selection tracking, wrapping and its own scroll-to-visible.
    // Scrolling alone never requests a correction, so the reader can browse away from the caret.
    fileprivate func scheduleTypewriterScroll() {
        guard typewriterScrolling, !loadingDocument, !textView.trackingSelection, !typewriterScrollPending else { return }
        typewriterScrollPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.typewriterScrollPending = false
            self.positionInsertionLine()
        }
    }

    // Keep the text stationary when adding or removing space at the document edges.
    private func setVerticalInset(_ inset: CGFloat) {
        let delta = inset - textView.textContainerInset.height
        guard delta != 0 else { return }
        let origin = scroll.contentView.bounds.origin
        textView.textContainerInset.height = inset
        textView.sizeToFit()
        textView.scroll(NSPoint(x: origin.x, y: origin.y + delta))
    }

    private func positionInsertionLine() {
        let clip = scroll.contentView
        guard typewriterScrolling, !textView.trackingSelection, clip.bounds.height > 0 else { return }
        let target = clip.bounds.height * preferences.typewriterLinePosition.fraction
        // NSTextView uses the same inset at both ends. Leave enough room below the final line.
        setVerticalInset(ceil(clip.bounds.height - target))
        let range = textView.selectedRange()
        guard range.length == 0, range.location <= storage.length, textView.selectedRanges.count == 1,
              !textView.hasMarkedText(), let layout = textView.layoutManager else { return }
        // Use the visual line, not the paragraph. At a soft wrap the same character
        // offset may be at the end of one line or the beginning of the next.
        let index = range.location
        layout.ensureLayout(forCharacterRange: range)
        let row: NSRect
        if index == storage.length && layout.extraLineFragmentRect.height > 0 {
            row = layout.extraLineFragmentRect
        } else {
            guard storage.length > 0 else { return }
            var character = min(index, storage.length - 1)
            if textView.selectionAffinity == .upstream, index > 0,
               !(CharacterSet.newlines as NSCharacterSet).characterIsMember(storage.mutableString.character(at: index - 1)) {
                character = index - 1
            }
            let glyph = layout.glyphIndexForCharacter(at: character)
            row = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        }
        let offset = row.midY + textView.textContainerOrigin.y - (clip.bounds.minY + target)
        if abs(offset) > 0.5 {
            textView.scroll(NSPoint(x: clip.bounds.minX, y: clip.bounds.minY + offset))
        }
    }

    // Keep the same line under the pinch, or at the top of the viewport for menu commands.
    private func keepingPlace(near anchor: NSPoint? = nil, mapCharacter: (Int) -> Int = { $0 },
                              _ change: () -> Void) {
        defer { scheduleTypewriterScroll() }
        guard let layout = textView.layoutManager, let container = textView.textContainer,
              !textView.string.isEmpty else { change(); return }
        let origin = textView.textContainerOrigin
        let visible = scroll.contentView.bounds
        let point = NSPoint(x: max(0, (anchor?.x ?? visible.minX) - origin.x),
                            y: max(0, (anchor?.y ?? visible.minY) - origin.y))
        let index = layout.glyphIndex(for: point, in: container)
        let character = layout.characterIndexForGlyph(at: index)
        let offset = visible.minY - (layout.lineFragmentRect(forGlyphAt: index, effectiveRange: nil).minY + origin.y)
        func glyphX(_ glyph: Int) -> CGFloat {
            layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).minX + textView.textContainerOrigin.x
        }
        let anchorX = !wrapsLines && anchor != nil ? glyphX(index) : nil
        change()
        canvas.layoutSubtreeIfNeeded()
        guard storage.length > 0 else { return }
        let glyph = layout.glyphIndexForCharacter(at: min(mapCharacter(character), storage.length - 1))
        let y = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + textView.textContainerOrigin.y + offset
        let x = anchorX.map { visible.minX + glyphX(glyph) - $0 } ?? visible.minX
        textView.scroll(NSPoint(x: wrapsLines ? 0 : x, y: y))
    }

    @objc private func settingsChanged() {
        // Once the theme default matches a window toggle, follow future changes again.
        for dark in modeOverrides.keys where terminalFonts[dark] == nil {
            guard modeOverrides[dark] == preferences.defaultMode(dark: dark) else { continue }
            modeOverrides[dark] = nil
            window?.invalidateRestorableState()
        }
        keepingPlace { refreshDisplay() }
    }

    private func refreshDisplay() {
        applyFont()
        applyColors()
        fontItem?.toolTip = "Switch to \(fontMode.other.title) Font"
        themeItem?.toolTip = "Editor Theme: \(preferences.theme.title)"
        updateWidthControls()
    }

    private func applyFont() {
        let base = (fontMode == .monospaced ? terminalFonts[usesDarkTheme] : nil) ?? configuredFont
        let font = textZoom == 1 ? base : NSFontManager.shared.convert(base, toSize: base.pointSize * textZoom)
        if textView.font != font { textView.font = font }
    }

    private func setTextZoom(_ scale: CGFloat, near anchor: NSPoint? = nil) {
        guard scale.isFinite else { return }
        let bounded = min(Self.zoomSteps.last!, max(Self.zoomSteps.first!, scale))
        guard bounded != textZoom else { return }
        keepingPlace(near: anchor) {
            textZoom = bounded
            applyFont()
        }
        updateZoomButton()
        window?.invalidateRestorableState()
    }

    @objc private func pinchZoom(_ gesture: NSMagnificationGestureRecognizer) {
        switch gesture.state {
        case .began: pinchStartZoom = textZoom
        case .changed, .ended: break
        case .cancelled:
            setTextZoom(pinchStartZoom, near: gesture.location(in: textView))
            return
        default: return
        }
        setTextZoom(pinchStartZoom * (1 + gesture.magnification), near: gesture.location(in: textView))
    }

    @objc func increaseTextZoom(_ sender: Any?) {
        if let step = Self.zoomSteps.first(where: { $0 > textZoom }) { setTextZoom(step) }
    }

    @objc func decreaseTextZoom(_ sender: Any?) {
        if let step = Self.zoomSteps.last(where: { $0 < textZoom }) { setTextZoom(step) }
    }

    @objc func resetTextZoom(_ sender: Any?) { setTextZoom(1) }

    @objc private func chooseTextZoom(_ sender: NSMenuItem) {
        setTextZoom(CGFloat(sender.tag) / 100)
    }

    private func updateZoomButton() {
        let title = "\(Int((textZoom * 100).rounded()))%"
        zoomButton?.itemArray.first?.title = title
        zoomButton?.synchronizeTitleAndSelectedItem()
        zoomButton?.toolTip = "Text Zoom: \(title)"
        zoomButton?.setAccessibilityValue(title)
    }

    private func applyColors() {
        let dark = usesDarkTheme
        let foreground = preferences.color(dark: dark, background: false)
        let background = preferences.color(dark: dark, background: true)
        textView.appearance = preferences.theme == .system ? nil : NSAppearance(named: dark ? .darkAqua : .aqua)
        canvas.fill = background
        textView.backgroundColor = background
        textView.insertionPointColor = foreground
        if textView.textColor != foreground { textView.textColor = foreground }
    }

    private func configureWrap() {
        guard let container = textView.textContainer else { return }
        textView.isHorizontallyResizable = !wrapsLines
        scroll.hasHorizontalScroller = !wrapsLines
        textView.autoresizingMask = wrapsLines ? [.width] : []
        let viewport = scroll.contentSize
        textView.minSize = NSSize(width: 0, height: max(0, viewport.height))
        textView.setFrameSize(NSSize(width: max(1, viewport.width), height: max(1, textView.frame.height)))
        container.containerSize = NSSize(width: wrapsLines ? max(1, viewport.width - 2 * textView.textContainerInset.width) : CGFloat.greatestFiniteMagnitude,
                                         height: CGFloat.greatestFiniteMagnitude)
        container.widthTracksTextView = wrapsLines
        textView.sizeToFit()
    }

    @objc func chooseTerminalFont(_ sender: NSMenuItem) {
        keepingPlace {
            let dark = usesDarkTheme
            terminalFonts[dark] = sender.representedObject as? NSFont
            modeOverrides[dark] = terminalFonts[dark] == nil ? nil : .monospaced
            refreshDisplay()
        }
        window?.invalidateRestorableState()
    }

    @objc func toggleFont(_ sender: Any?) {
        keepingPlace {
            let dark = usesDarkTheme
            let next = fontMode.other
            modeOverrides[dark] = next == preferences.defaultMode(dark: dark) ? nil : next
            refreshDisplay()
        }
        window?.invalidateRestorableState()
    }
    @objc func toggleWrap(_ sender: Any?) {
        keepingPlace { wrapsLines.toggle(); configureWrap() }
        window?.invalidateRestorableState()
    }
    @objc func cycleTheme(_ sender: Any?) { preferences.theme = preferences.theme.next }
    @objc func chooseTheme(_ sender: NSMenuItem) {
        if let theme = EditorTheme(rawValue: sender.representedObject as? String ?? "") { preferences.theme = theme }
    }
    @objc func narrower(_ sender: Any?) {
        setWidth((fullWidth ? min(canvas.bounds.width, Self.maximumWidth) : columnWidth) - 48, full: false)
    }
    @objc func wider(_ sender: Any?) {
        if columnWidth + 48 > Self.maximumWidth { setWidth(columnWidth, full: true) }
        else { setWidth(columnWidth + 48, full: fullWidth) }
    }
    @objc func toggleFullWidth(_ sender: Any?) { setWidth(columnWidth, full: !fullWidth) }
    @objc private func slideWidth(_ sender: NSSlider) { setWidth(sender.doubleValue.rounded(), full: false) }

    private func setWidth(_ width: Double, full: Bool) {
        guard isFullScreen else { return }
        columnWidth = min(Self.maximumWidth, max(Self.minimumWidth, width))
        fullWidth = full
        updateWidthLayout()
        window?.invalidateRestorableState()
    }

    @objc private func updateWidthLayout() {
        if !isFullScreen && widthPopover.isShown { widthPopover.performClose(nil) }
        keepingPlace {
            widthConstraint.constant = columnWidth
            let useColumn = isFullScreen && !fullWidth
            widthConstraint.isActive = useColumn
            fillConstraint.isActive = !useColumn
            canvas.layoutSubtreeIfNeeded()
            if !wrapsLines { configureWrap() }
        }
        updateWidthControls()
    }

    private func updateWidthControls() {
        widthLabel.stringValue = fullWidth ? "Full Width" : "\(Int(columnWidth)) pt"
        slider.doubleValue = columnWidth
        slider.isEnabled = isFullScreen && !fullWidth
        fullWidthCheck.isEnabled = isFullScreen
        fullWidthCheck.state = fullWidth ? .on : .off
        widthItem?.isEnabled = isFullScreen
        (widthItem?.view as? NSButton)?.isEnabled = isFullScreen
        widthItem?.toolTip = isFullScreen ? "Text Width: \(widthLabel.stringValue)" : "Adjust text width in full screen"
    }

    @objc func showWidth(_ sender: Any?) {
        guard isFullScreen else { return }
        if widthPopover.isShown { widthPopover.performClose(nil); return }
        if widthPopover.contentViewController == nil {
            slider.minValue = Self.minimumWidth
            slider.maxValue = Self.maximumWidth
            slider.target = self
            slider.action = #selector(slideWidth(_:))
            slider.isContinuous = true
            slider.setAccessibilityLabel("Text width in points")
            fullWidthCheck.target = self
            fullWidthCheck.action = #selector(toggleFullWidth(_:))
            let title = NSTextField(labelWithString: "Text Width")
            title.font = .boldSystemFont(ofSize: 13)
            widthLabel.textColor = .secondaryLabelColor
            let row = NSStackView(views: [title, NSView(), widthLabel])
            let stack = NSStackView(views: [row, slider, fullWidthCheck])
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 12
            stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
            for view in [row, slider] { view.widthAnchor.constraint(equalToConstant: 224).isActive = true }
            let controller = NSViewController()
            controller.view = stack
            widthPopover.contentViewController = controller
            widthPopover.behavior = .transient
            widthPopover.contentSize = NSSize(width: 256, height: 112)
        }
        updateWidthControls()
        if let view = widthItem?.view, view.window != nil {
            widthPopover.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        } else {
            widthPopover.show(relativeTo: NSRect(x: canvas.bounds.midX, y: canvas.safeAreaRect.maxY, width: 1, height: 1),
                              of: canvas, preferredEdge: .minY)
        }
    }

    func themeMenu() -> NSMenu {
        let menu = NSMenu(title: "Editor Theme")
        for theme in EditorTheme.allCases {
            let item = menu.addItem(withTitle: theme.title, action: #selector(chooseTheme(_:)), keyEquivalent: "")
            item.representedObject = theme.rawValue
            item.target = self
        }
        return menu
    }

    private static let fontID = NSToolbarItem.Identifier("Edit.Font")
    private static let themeID = NSToolbarItem.Identifier("Edit.Theme")
    private static let widthID = NSToolbarItem.Identifier("Edit.Width")
    private static let zoomID = NSToolbarItem.Identifier("Edit.TextZoom")

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, Self.fontID, Self.zoomID, Self.themeID, Self.widthID]
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.fontID, Self.zoomID, Self.themeID, Self.widthID, .flexibleSpace, .space]
    }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item: NSToolbarItem
        switch id {
        case Self.zoomID:
            item = NSToolbarItem(itemIdentifier: id)
            item.label = "Text Zoom"
            let button = NSPopUpButton(frame: .zero, pullsDown: true)
            button.bezelStyle = .texturedRounded
            button.setAccessibilityLabel("Text zoom")
            button.addItem(withTitle: "")
            for step in Self.zoomSteps {
                let percent = Int((step * 100).rounded())
                let option = NSMenuItem(title: "\(percent)%", action: #selector(chooseTextZoom(_:)), keyEquivalent: "")
                option.tag = percent
                option.target = self
                button.menu?.addItem(option)
            }
            item.view = button
            zoomButton = button
            updateZoomButton()
        case Self.fontID:
            item = NSToolbarItem(itemIdentifier: id)
            item.label = "Font"
            item.image = NSImage(systemSymbolName: "textformat", accessibilityDescription: "Switch font")
            item.action = #selector(toggleFont(_:))
            item.toolTip = "Switch to \(fontMode.other.title) Font"
            fontItem = item
        case Self.themeID:
            let choice = NSMenuToolbarItem(itemIdentifier: id)
            choice.menu = themeMenu()
            choice.showsIndicator = true
            choice.image = NSImage(systemSymbolName: "circle.lefthalf.filled", accessibilityDescription: "Editor theme")
            choice.label = "Theme"
            choice.toolTip = "Editor Theme: \(preferences.theme.title)"
            choice.action = #selector(cycleTheme(_:))
            themeItem = choice
            item = choice
        case Self.widthID:
            item = NSToolbarItem(itemIdentifier: id)
            item.autovalidates = false
            item.label = "Text Width"
            let button = NSButton(image: NSImage(systemSymbolName: "arrow.left.and.right", accessibilityDescription: "Text width")!,
                                  target: self, action: #selector(showWidth(_:)))
            button.bezelStyle = .texturedRounded
            button.setAccessibilityLabel("Text width")
            item.view = button
            item.action = #selector(showWidth(_:))
            widthItem = item
            updateWidthControls()
        default: return nil
        }
        item.paletteLabel = item.label
        item.target = self
        return item
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleBookmark(_:)):
            item.state = bookmarkRange.length > 0 ? .on : .off
            return canToggleBookmark
        case #selector(increaseTextZoom(_:)): return textZoom < Self.zoomSteps.last!
        case #selector(decreaseTextZoom(_:)): return textZoom > Self.zoomSteps.first!
        case #selector(chooseTextZoom(_:)): item.state = CGFloat(item.tag) / 100 == textZoom ? .on : .off
        case #selector(chooseTerminalFont(_:)):
            item.state = (item.representedObject as? NSFont) == terminalFonts[usesDarkTheme] ? .on : .off
        case #selector(toggleFont(_:)): item.state = fontMode == .monospaced ? .on : .off
        case #selector(toggleTypewriterScrolling(_:)): item.state = typewriterScrolling ? .on : .off
        case #selector(toggleWrap(_:)): item.state = wrapsLines ? .on : .off
        case #selector(showWidth(_:)): return isFullScreen
        case #selector(toggleFullWidth(_:)):
            item.state = isFullScreen && fullWidth ? .on : .off
            return isFullScreen
        case #selector(chooseTheme(_:)): item.state = item.representedObject as? String == preferences.theme.rawValue ? .on : .off
        case #selector(narrower(_:)): return isFullScreen && (fullWidth || columnWidth > Self.minimumWidth)
        case #selector(wider(_:)): return isFullScreen && !fullWidth
        default: break
        }
        return true
    }

    override func encodeRestorableState(with coder: NSCoder) {
        super.encodeRestorableState(with: coder)
        for dark in [false, true] {
            let prefix = dark ? "Edit.dark." : "Edit.light."
            if let mode = modeOverrides[dark] { coder.encode(mode.rawValue, forKey: prefix + "mode") }
            if let font = terminalFonts[dark] { coder.encode(font.fontName, forKey: prefix + "terminalFont") }
        }
        coder.encode(Double(textZoom), forKey: "Edit.zoom")
        coder.encode(columnWidth, forKey: "Edit.width")
        coder.encode(fullWidth, forKey: "Edit.full")
        coder.encode(wrapsLines, forKey: "Edit.wrap")
        coder.encode(typewriterScrolling, forKey: "Edit.typewriter")
    }
    override func restoreState(with coder: NSCoder) {
        super.restoreState(with: coder)
        guard coder.containsValue(forKey: "Edit.width") else { return }
        func string(_ key: String) -> String? {
            guard coder.containsValue(forKey: key) else { return nil }
            return coder.decodeObject(of: NSString.self, forKey: key) as? String
        }
        for dark in [false, true] {
            let prefix = dark ? "Edit.dark." : "Edit.light."
            modeOverrides[dark] = string(prefix + "mode").flatMap(FontMode.init(rawValue:))
            if let name = string(prefix + "terminalFont") {
                terminalFonts[dark] = TerminalFonts.presets.first { $0.fontName == name }
            }
        }
        if coder.containsValue(forKey: "Edit.mono") {
            modeOverrides[usesDarkTheme] = coder.decodeBool(forKey: "Edit.mono") ? .monospaced : .proportional
            if let name = string("Edit.terminalFont") {
                terminalFonts[usesDarkTheme] = TerminalFonts.presets.first { $0.fontName == name }
            }
        }
        wrapsLines = coder.decodeBool(forKey: "Edit.wrap")
        typewriterScrolling = coder.decodeBool(forKey: "Edit.typewriter")
        if coder.containsValue(forKey: "Edit.zoom") { setTextZoom(CGFloat(coder.decodeDouble(forKey: "Edit.zoom"))) }
        columnWidth = min(Self.maximumWidth, max(Self.minimumWidth, coder.decodeDouble(forKey: "Edit.width")))
        fullWidth = coder.decodeBool(forKey: "Edit.full")
        updateWidthLayout()
        configureWrap()
        refreshDisplay()
    }
}
