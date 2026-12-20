import AppKit
import CoreText

enum TerminalFonts {
    // Register for this process only, before AppKit builds the font menus.
    static func register() {
        for url in Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? [] {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    static let presets: [NSFont] = {
        var fonts = [
            NSFont(name: "Glass_TTY_VT220", size: 20),
            NSFont(name: "MatrixMonoRaster-Regular", size: 20),
            NSFont(name: "VT323-Regular", size: 24)
        ].compactMap { $0 }
        if let installed = NSFontManager.shared.font(withFamily: "VT220 ROM", traits: [], weight: 5, size: 20),
           installed.familyName == "VT220 ROM" {
            fonts.insert(installed, at: 0)
        }
        return fonts
    }()
}
