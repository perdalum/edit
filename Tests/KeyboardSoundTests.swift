import AppKit
import AVFAudio
import XCTest
@testable import Edit

@MainActor
final class KeyboardSoundTests: XCTestCase {
    func testKeyboardSoundFiltering() throws {
        func key(_ text: String, _ flags: NSEvent.ModifierFlags = [], repeating: Bool = false) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                             windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text,
                             isARepeat: repeating, keyCode: 0)!
        }
        let style = KeyboardSound.mechanical
        XCTAssertNil(KeyboardSound.off.sample(for: key("a")))
        XCTAssertNil(style.sample(for: key("v", .command)))
        XCTAssertNil(style.sample(for: key("p", .control)))
        XCTAssertNil(style.sample(for: key("a", repeating: true)))
        XCTAssertNil(style.sample(for: key("\u{f701}", .function)))
        XCTAssertNil(style.sample(for: key("")))
        XCTAssertEqual(style.sample(for: key("Ø", .shift)), .key)
        XCTAssertEqual(style.sample(for: key("@", .option)), .key)
        XCTAssertEqual(style.sample(for: key(" ")), .space)
        XCTAssertEqual(style.sample(for: key("\r")), .enter)
        XCTAssertEqual(style.sample(for: key("\u{7f}")), .delete)
        XCTAssertEqual(style.sample(for: key("\u{f728}", .function)), .delete)
        XCTAssertEqual(KeyboardSound.terminal.sample(for: key(" ")), .terminal)
    }

    func testKeyboardSoundAssetsAndPreferences() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = Preferences(defaults: defaults)
        XCTAssertEqual(prefs.keyboardSound, .off)
        XCTAssertEqual(prefs.keyboardVolume, 0.25)
        prefs.keyboardSound = .mechanical
        prefs.keyboardVolume = 0.6
        XCTAssertEqual(Preferences(defaults: defaults).keyboardSound, .mechanical)
        XCTAssertEqual(Preferences(defaults: defaults).keyboardVolume, 0.6)
        for sample in KeyboardSound.Sample.allCases {
            let url = try XCTUnwrap(Bundle.main.url(forResource: sample.rawValue, withExtension: "wav"))
            let file = try AVAudioFile(forReading: url)
            XCTAssertGreaterThan(file.length, 0)
            XCTAssertLessThan(Double(file.length) / file.fileFormat.sampleRate, 0.1)
        }
    }
}
