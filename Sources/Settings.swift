import AppKit

final class SettingsController: NSWindowController {
    private let prefs = Preferences.shared
    private var fontMenus = [FontMode: NSPopUpButton]()
    private var sizeMenus = [FontMode: NSComboBox]()
    private let sounds = NSPopUpButton()
    private let volume = NSSlider()
    private let previewSound = NSButton(title: "Test", target: nil, action: nil)
    private var wells: [NSColorWell] = []
    private var previews: [NSTextField] = []

    init() {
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

        content.addArrangedSubview(heading("Editor Fonts"))
        for mode in FontMode.allCases {
            let label = NSTextField(labelWithString: mode.title)
            label.widthAnchor.constraint(equalToConstant: 94).isActive = true
            let menu = NSPopUpButton()
            let defaultFont: NSFont = mode == .monospaced ? .monospacedSystemFont(ofSize: 14, weight: .regular) : .systemFont(ofSize: 16)
            menu.addItem(withTitle: "System \(mode.title)")
            menu.lastItem?.representedObject = defaultFont
            for (family, font) in fonts where font.fontDescriptor.symbolicTraits.contains(.monoSpace) == (mode == .monospaced) {
                menu.addItem(withTitle: family)
                menu.lastItem?.representedObject = font
            }
            menu.widthAnchor.constraint(equalToConstant: 188).isActive = true
            menu.target = self
            menu.action = #selector(updateFont(_:))
            menu.setAccessibilityLabel("\(mode.title) font")
            let size = NSComboBox()
            size.widthAnchor.constraint(equalToConstant: 66).isActive = true
            size.addItems(withObjectValues: [10, 11, 12, 13, 14, 16, 18, 20, 24, 28, 32, 36, 48, 64])
            size.target = self
            size.action = #selector(updateFont(_:))
            size.setAccessibilityLabel("\(mode.title) font size in points")
            fontMenus[mode] = menu
            sizeMenus[mode] = size
            content.addArrangedSubview(NSStackView(views: [label, menu, size, NSTextField(labelWithString: "pt")]))
        }

        let divider = NSBox()
        divider.boxType = .separator
        divider.widthAnchor.constraint(equalToConstant: 400).isActive = true
        content.addArrangedSubview(divider)
        content.setCustomSpacing(16, after: divider)
        content.addArrangedSubview(heading("Keyboard Sound"))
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
        let row = NSStackView(views: [sounds, NSTextField(labelWithString: "Volume"), volume, previewSound])
        content.addArrangedSubview(row)
        content.setCustomSpacing(16, after: row)

        content.addArrangedSubview(heading("Typewriter Scrolling"))
        let position = NSPopUpButton()
        position.setAccessibilityLabel("Typewriter line position")
        for choice in TypewriterLinePosition.allCases {
            position.addItem(withTitle: choice.title)
            position.lastItem?.representedObject = choice
        }
        position.selectItem(withTitle: prefs.typewriterLinePosition.title)
        position.target = self
        position.action = #selector(updateTypewriterPosition(_:))
        let positionRow = NSStackView(views: [NSTextField(labelWithString: "Line position"), position])
        content.addArrangedSubview(positionRow)
        content.setCustomSpacing(16, after: positionRow)

        content.addArrangedSubview(heading("Editor Colors"))
        let cards = NSStackView()
        cards.spacing = 16
        for dark in [false, true] {
            let name = dark ? "Dark" : "Light"
            let preview = NSTextField(labelWithString: "Aa   Plain text")
            preview.font = .systemFont(ofSize: 17)
            preview.alignment = .center
            preview.drawsBackground = true
            preview.isBezeled = false
            preview.widthAnchor.constraint(equalToConstant: 188).isActive = true
            preview.heightAnchor.constraint(equalToConstant: 32).isActive = true
            previews.append(preview)
            let group = NSStackView(views: [heading(name), preview])
            group.orientation = .vertical
            group.alignment = .leading
            group.spacing = 8
            for background in [false, true] {
                let nameOfColor = background ? "Background" : "Text"
                let well = NSColorWell()
                well.colorWellStyle = .minimal
                well.tag = (dark ? 2 : 0) + (background ? 1 : 0)
                well.target = self
                well.action = #selector(updateColor(_:))
                well.setAccessibilityLabel("\(name) theme \(nameOfColor.lowercased()) color")
                wells.append(well)
                let row = NSStackView(views: [well, NSTextField(labelWithString: nameOfColor)])
                well.widthAnchor.constraint(equalToConstant: 44).isActive = true
                group.addArrangedSubview(row)
            }
            let reset = NSButton(title: "Restore Defaults", target: self, action: #selector(resetColors(_:)))
            reset.tag = dark ? 1 : 0
            reset.setAccessibilityLabel("Restore \(name.lowercased()) theme colors")
            group.addArrangedSubview(reset)
            cards.addArrangedSubview(group)
        }
        content.addArrangedSubview(cards)
        window.contentView = content
        window.setContentSize(content.fittingSize)
        window.center()
        refresh()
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

    private func refresh() {
        refreshSoundControls()
        for mode in FontMode.allCases {
            let font = prefs.font(mode)
            let menu = fontMenus[mode]!
            menu.select(menu.itemArray.first { ($0.representedObject as? NSFont)?.fontName == font.fontName } ?? menu.itemArray[0])
            sizeMenus[mode]?.doubleValue = font.pointSize
        }
        for well in wells { well.color = prefs.color(dark: well.tag >= 2, background: well.tag % 2 == 1) }
        for (i, preview) in previews.enumerated() {
            preview.textColor = prefs.color(dark: i == 1, background: false)
            preview.backgroundColor = prefs.color(dark: i == 1, background: true)
        }
    }

    @objc private func updateFont(_ sender: NSControl) {
        guard let mode = FontMode.allCases.first(where: { sender === fontMenus[$0] || sender === sizeMenus[$0] }),
              let base = fontMenus[mode]?.selectedItem?.representedObject as? NSFont,
              let size = sizeMenus[mode]?.doubleValue, (6...288).contains(size) else { refresh(); return }
        prefs.setFont(NSFontManager.shared.convert(base, toSize: size), mode: mode)
        refresh()
    }

    @objc private func updateColor(_ sender: NSColorWell) {
        prefs.setColor(sender.color, dark: sender.tag >= 2, background: sender.tag % 2 == 1)
        refresh()
    }

    @objc private func resetColors(_ sender: NSButton) { prefs.resetColors(dark: sender.tag == 1); refresh() }
}
