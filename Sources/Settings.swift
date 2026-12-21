import AppKit

final class SettingsController: NSWindowController {
    private let prefs: Preferences
    private let theme = NSSegmentedControl(labels: EditorTheme.allCases.map(\.title), trackingMode: .selectOne,
                                           target: nil, action: nil)
    private let sounds = NSPopUpButton()
    private let volume = NSSlider()
    private let previewSound = NSButton(title: "Test", target: nil, action: nil)

    init(preferences: Preferences = .shared) {
        prefs = preferences
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "Settings"
        window.isReleasedWhenClosed = false
        let content = NSStackView()
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 12
        content.edgeInsets = NSEdgeInsets(top: 22, left: 24, bottom: 24, right: 24)
        let fonts = NSFontManager.shared.availableFontFamilies.compactMap { family -> (String, NSFont)? in
            guard let font = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: 14) else { return nil }
            return (family, font)
        }.sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }

        theme.target = self
        theme.action = #selector(updateTheme(_:))
        theme.setAccessibilityLabel("Editor theme")
        theme.segmentDistribution = .fillEqually
        theme.widthAnchor.constraint(equalToConstant: 264).isActive = true
        let themeRow = NSStackView(views: [heading("Editor Theme"), NSView(), theme])
        content.addArrangedSubview(themeRow)
        let columns = NSStackView()
        columns.spacing = 24
        for dark in [false, true] {
            columns.addArrangedSubview(ThemeSettings(dark: dark, fonts: fonts, preferences: prefs))
        }
        let hint = NSTextField(labelWithString: "Choose a default font for each theme. Press ⇧⌘M to switch fonts in a document window.")
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        content.addArrangedSubview(hint)
        content.addArrangedSubview(columns)
        let divider = NSBox()
        divider.boxType = .separator
        themeRow.widthAnchor.constraint(equalTo: columns.widthAnchor).isActive = true
        content.addArrangedSubview(divider)
        divider.widthAnchor.constraint(equalTo: columns.widthAnchor).isActive = true
        content.setCustomSpacing(16, after: divider)
        sounds.addItems(withTitles: KeyboardSound.allCases.map(\.rawValue))
        sounds.setAccessibilityLabel("Keyboard sound")
        sounds.selectItem(withTitle: prefs.keyboardSound.rawValue)
        sounds.target = self
        sounds.action = #selector(updateSound(_:))
        volume.setAccessibilityLabel("Keyboard volume")
        volume.minValue = 0
        volume.maxValue = 1
        volume.floatValue = prefs.keyboardVolume
        volume.target = self
        volume.action = #selector(updateSound(_:))
        volume.widthAnchor.constraint(equalToConstant: 104).isActive = true
        previewSound.target = self
        previewSound.action = #selector(testSound(_:))
        previewSound.setAccessibilityLabel("Test keyboard sound")
        let row = NSStackView(views: [heading("Keyboard Sound"), NSView(), sounds, NSTextField(labelWithString: "Volume"), volume, previewSound])
        content.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: columns.widthAnchor).isActive = true
        content.setCustomSpacing(16, after: row)

        let position = NSPopUpButton()
        position.setAccessibilityLabel("Typewriter line position")
        for choice in TypewriterLinePosition.allCases {
            position.addItem(withTitle: choice.title)
            position.lastItem?.representedObject = choice
        }
        position.selectItem(withTitle: prefs.typewriterLinePosition.title)
        position.target = self
        position.action = #selector(updateTypewriterPosition(_:))
        let positionRow = NSStackView(views: [heading("Typewriter Scrolling"), NSView(),
                                              NSTextField(labelWithString: "Line position"), position])
        content.addArrangedSubview(positionRow)
        positionRow.widthAnchor.constraint(equalTo: columns.widthAnchor).isActive = true
        window.contentView = content
        window.setContentSize(content.fittingSize)
        window.center()
        refreshSoundControls()
        syncTheme()
        NotificationCenter.default.addObserver(self, selector: #selector(syncTheme),
                                               name: Preferences.changed, object: nil)
    }

    @objc private func syncTheme() {
        theme.selectedSegment = EditorTheme.allCases.firstIndex(of: prefs.theme)!
    }

    @objc private func updateTheme(_ sender: NSSegmentedControl) {
        prefs.theme = EditorTheme.allCases[sender.selectedSegment]
    }

    required init?(coder: NSCoder) { fatalError("Settings is constructed programmatically") }

    private func heading(_ title: String) -> NSTextField {
        let field = NSTextField(labelWithString: title)
        field.font = .boldSystemFont(ofSize: 13)
        return field
    }

    @objc private func updateTypewriterPosition(_ sender: NSPopUpButton) {
        if let position = sender.selectedItem?.representedObject as? TypewriterLinePosition {
            prefs.typewriterLinePosition = position
        }
    }

    @objc private func updateSound(_ sender: NSControl) {
        if sender === sounds, let style = KeyboardSound(rawValue: sounds.titleOfSelectedItem ?? "") {
            prefs.keyboardSound = style
            KeyboardPlayer.shared.prepare(style)
        } else if sender === volume {
            prefs.keyboardVolume = volume.floatValue
        }
        refreshSoundControls()
    }

    @objc private func testSound(_ sender: Any?) {
        KeyboardPlayer.shared.play(prefs.keyboardSound == .terminal ? .terminal : .key, volume: prefs.keyboardVolume)
    }

    private func refreshSoundControls() {
        volume.isEnabled = prefs.keyboardSound != .off
        previewSound.isEnabled = volume.isEnabled && prefs.keyboardVolume > 0
    }
}

private final class ThemeSettings: NSStackView {
    private let dark: Bool
    private let prefs: Preferences
    private let fonts: [(String, NSFont)]
    private let modes: [FontMode] = [.monospaced, .proportional]
    private let preview = NSBox()
    private let sample = NSTextField(labelWithString: "The quick brown fox\njumps over the lazy dog.")
    private let modeControl: NSSegmentedControl
    private let fontMenu = NSPopUpButton()
    private let size = NSComboBox()
    private let ink = NSColorWell()
    private let paper = NSColorWell()
    private var mode: FontMode { prefs.defaultMode(dark: dark) }

    init(dark: Bool, fonts: [(String, NSFont)], preferences: Preferences) {
        self.dark = dark
        self.fonts = fonts
        self.prefs = preferences
        modeControl = NSSegmentedControl(labels: modes.map(\.title), trackingMode: .selectOne, target: nil, action: nil)
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 10
        let name = dark ? "Dark" : "Light"
        let title = NSTextField(labelWithString: name)
        title.font = .boldSystemFont(ofSize: 13)
        let reset = NSButton(title: "Restore Defaults", target: self, action: #selector(resetTheme))
        reset.controlSize = .small
        reset.setAccessibilityLabel("Restore \(name.lowercased()) fonts and colors")
        let header = NSStackView(views: [title, NSView(), reset])

        preview.boxType = .custom
        preview.cornerRadius = 8
        preview.borderWidth = 1
        preview.borderColor = .separatorColor
        preview.contentViewMargins = .zero
        preview.heightAnchor.constraint(equalToConstant: 88).isActive = true
        sample.maximumNumberOfLines = 2
        sample.lineBreakMode = .byTruncatingTail
        sample.translatesAutoresizingMaskIntoConstraints = false
        preview.contentView?.addSubview(sample)
        sample.leadingAnchor.constraint(equalTo: preview.leadingAnchor, constant: 14).isActive = true
        sample.trailingAnchor.constraint(equalTo: preview.trailingAnchor, constant: -14).isActive = true
        sample.centerYAnchor.constraint(equalTo: preview.centerYAnchor).isActive = true
        sample.setAccessibilityLabel("\(name) font preview")

        modeControl.segmentDistribution = .fillEqually
        modeControl.target = self
        modeControl.action = #selector(chooseDefaultMode)
        modeControl.setAccessibilityLabel("\(name) default font")
        fontMenu.target = self
        fontMenu.action = #selector(chooseThemeFont)
        fontMenu.setAccessibilityLabel("\(name) font family")
        fontMenu.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        size.addItems(withObjectValues: [10, 11, 12, 13, 14, 16, 18, 20, 24, 28, 32, 36, 48, 64])
        size.widthAnchor.constraint(equalToConstant: 66).isActive = true
        size.target = self
        size.action = #selector(chooseThemeFont)
        size.setAccessibilityLabel("\(name) font size in points")
        let fontRow = NSStackView(views: [fontMenu, size, NSTextField(labelWithString: "pt")])
        fontMenu.setContentHuggingPriority(.defaultLow, for: .horizontal)
        for well in [ink, paper] {
            well.colorWellStyle = .minimal
            well.widthAnchor.constraint(equalToConstant: 44).isActive = true
            well.target = self
            well.action = #selector(changeColor(_:))
            well.setAccessibilityLabel("\(name) \(well === ink ? "text" : "background") color")
        }
        let colors = NSStackView(views: [NSTextField(labelWithString: "Text"), ink, NSView(),
                                         NSTextField(labelWithString: "Background"), paper])
        widthAnchor.constraint(equalToConstant: 296).isActive = true
        for row in [header, preview, modeControl, fontRow, colors] as [NSView] {
            addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("Theme settings are constructed programmatically") }

    private func refresh() {
        modeControl.selectedSegment = modes.firstIndex(of: mode)!
        let font = prefs.font(mode, dark: dark)
        fontMenu.removeAllItems()
        fontMenu.addItem(withTitle: "System \(mode.title)")
        fontMenu.lastItem?.representedObject = mode.systemFont(size: 16)
        for (family, face) in fonts where face.fontDescriptor.symbolicTraits.contains(.monoSpace) == (mode == .monospaced) {
            fontMenu.addItem(withTitle: family)
            fontMenu.lastItem?.representedObject = face
        }
        if let item = fontMenu.itemArray.first(where: { ($0.representedObject as? NSFont)?.fontName == font.fontName }) {
            fontMenu.select(item)
        } else {
            fontMenu.addItem(withTitle: font.displayName ?? font.fontName)
            fontMenu.lastItem?.representedObject = font
            fontMenu.select(fontMenu.lastItem)
        }
        size.doubleValue = font.pointSize
        ink.color = prefs.color(dark: dark, background: false)
        paper.color = prefs.color(dark: dark, background: true)
        sample.font = NSFontManager.shared.convert(font, toSize: min(30, font.pointSize))
        updatePreviewColors()
    }

    private func updatePreviewColors() {
        sample.textColor = ink.color
        preview.fillColor = paper.color
    }

    @objc private func chooseDefaultMode() {
        prefs.setDefaultMode(modes[modeControl.selectedSegment], dark: dark)
        refresh()
    }

    @objc private func chooseThemeFont() {
        guard let font = fontMenu.selectedItem?.representedObject as? NSFont,
              (6...288).contains(size.doubleValue) else { refresh(); return }
        prefs.setFont(NSFontManager.shared.convert(font, toSize: size.doubleValue), mode: mode, dark: dark)
        refresh()
    }

    @objc private func changeColor(_ sender: NSColorWell) {
        prefs.setColor(sender.color, dark: dark, background: sender === paper)
        updatePreviewColors()
    }

    @objc private func resetTheme() {
        prefs.resetAppearance(dark: dark)
        refresh()
    }
}
