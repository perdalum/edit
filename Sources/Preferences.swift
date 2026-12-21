import AppKit

enum FontMode: String, CaseIterable {
    case proportional, monospaced
    var title: String { self == .monospaced ? "Monospaced" : "Proportional" }
    var other: Self { self == .monospaced ? .proportional : .monospaced }

    func systemFont(size: CGFloat) -> NSFont {
        self == .monospaced ? .monospacedSystemFont(ofSize: size, weight: .regular) : .systemFont(ofSize: size)
    }

    func defaultFont(dark: Bool) -> NSFont {
        switch (self, dark) {
        case (.monospaced, false): return NSFont(name: "Courier", size: 18) ?? systemFont(size: 18)
        case (.monospaced, true): return NSFont(name: "Glass_TTY_VT220", size: 20) ?? systemFont(size: 20)
        case (.proportional, false): return NSFont(name: "AmericanTypewriter", size: 16) ?? systemFont(size: 16)
        case (.proportional, true): return systemFont(size: 16)
        }
    }
}

enum TypewriterLinePosition: String, CaseIterable {
    case middle, topFifth

    var title: String { self == .middle ? "Middle of Window" : "20% from Top" }
    var fraction: CGFloat { self == .middle ? 0.5 : 0.2 }
}

enum EditorTheme: String, CaseIterable {
    case system, light, dark
    var title: String { rawValue.capitalized }
    var next: Self {
        switch self { case .system: return .light; case .light: return .dark; case .dark: return .system }
    }

    func isDark(in appearance: NSAppearance) -> Bool {
        self == .dark || (self == .system && appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
    }
}

final class Preferences {
    static let shared = Preferences()
    static let changed = Notification.Name("EditorPreferencesChanged")
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    private func notify() { NotificationCenter.default.post(name: Self.changed, object: self) }

    var typewriterLinePosition: TypewriterLinePosition {
        get { TypewriterLinePosition(rawValue: defaults.string(forKey: "typewriterLinePosition") ?? "") ?? .middle }
        set { defaults.set(newValue.rawValue, forKey: "typewriterLinePosition"); notify() }
    }

    var keyboardSound: KeyboardSound {
        get { KeyboardSound(rawValue: defaults.string(forKey: "keyboardSound") ?? "") ?? .off }
        set { defaults.set(newValue.rawValue, forKey: "keyboardSound") }
    }

    var keyboardVolume: Float {
        get { defaults.object(forKey: "keyboardVolume") as? Float ?? 0.25 }
        set { defaults.set(min(1, max(0, newValue)), forKey: "keyboardVolume") }
    }

    var theme: EditorTheme {
        get { EditorTheme(rawValue: defaults.string(forKey: "theme") ?? "") ?? .system }
        set { defaults.set(newValue.rawValue, forKey: "theme"); notify() }
    }

    private func fontKey(dark: Bool) -> String { dark ? "darkFont" : "lightFont" }

    func defaultMode(dark: Bool) -> FontMode {
        FontMode(rawValue: defaults.string(forKey: fontKey(dark: dark) + ".mode") ?? "") ?? .monospaced
    }

    func setDefaultMode(_ mode: FontMode, dark: Bool) {
        defaults.set(mode.rawValue, forKey: fontKey(dark: dark) + ".mode")
        notify()
    }

    func font(_ mode: FontMode, dark: Bool) -> NSFont {
        let key = fontKey(dark: dark) + "." + mode.rawValue
        // Use the previous shared choice until this theme has its own setting.
        let prefix = defaults.string(forKey: key + "Name") == nil ? mode.rawValue : key
        guard let name = defaults.string(forKey: prefix + "Name") else { return mode.defaultFont(dark: dark) }
        let size = defaults.double(forKey: prefix + "Size")
        guard (6...288).contains(size) else { return mode.defaultFont(dark: dark) }
        if name == "system" || name == mode.systemFont(size: size).fontName { return mode.systemFont(size: size) }
        return NSFont(name: name, size: size) ?? mode.defaultFont(dark: dark)
    }

    private func storeFont(_ font: NSFont, mode: FontMode, dark: Bool) {
        let key = fontKey(dark: dark) + "." + mode.rawValue
        defaults.set(font == mode.systemFont(size: font.pointSize) ? "system" : font.fontName, forKey: key + "Name")
        defaults.set(font.pointSize, forKey: key + "Size")
    }

    func setFont(_ font: NSFont, mode: FontMode, dark: Bool) {
        storeFont(font, mode: mode, dark: dark)
        notify()
    }

    func resetAppearance(dark: Bool) {
        defaults.removeObject(forKey: fontKey(dark: dark) + ".mode")
        for mode in FontMode.allCases { storeFont(mode.defaultFont(dark: dark), mode: mode, dark: dark) }
        resetColors(dark: dark)
    }

    func color(dark: Bool, background: Bool) -> NSColor {
        let key = colorKey(dark, background)
        if let components = defaults.array(forKey: key) as? [CGFloat], components.count == 3 {
            return NSColor(srgbRed: components[0], green: components[1], blue: components[2], alpha: 1)
        }
        if dark {
            return background
                ? NSColor(srgbRed: 0x12 / 255.0, green: 0x0E / 255.0, blue: 0x09 / 255.0, alpha: 1)
                : NSColor(srgbRed: 1, green: 0xB8 / 255.0, blue: 0x4C / 255.0, alpha: 1)
        }
        let name: NSAppearance.Name = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? .accessibilityHighContrastAqua : .aqua
        let appearance = NSAppearance(named: name)!
        var color = NSColor.textColor
        appearance.performAsCurrentDrawingAppearance {
            color = (background ? NSColor.textBackgroundColor : NSColor.textColor).usingColorSpace(.sRGB)!
        }
        return color
    }

    func setColor(_ color: NSColor, dark: Bool, background: Bool) {
        guard let rgb = color.usingColorSpace(.sRGB) else { return }
        defaults.set([rgb.redComponent, rgb.greenComponent, rgb.blueComponent], forKey: colorKey(dark, background))
        notify()
    }

    func resetColors(dark: Bool) {
        for background in [true, false] { defaults.removeObject(forKey: colorKey(dark, background)) }
        notify()
    }

    private func colorKey(_ dark: Bool, _ background: Bool) -> String {
        (dark ? "dark" : "light") + (background ? "Background" : "Text")
    }
}
