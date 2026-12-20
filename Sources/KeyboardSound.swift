import AppKit
import AVFAudio

enum KeyboardSound: String, CaseIterable {
    case off = "Off"
    case terminal = "Terminal Tick"
    case mechanical = "Mechanical"

    enum Sample: String, CaseIterable {
        case terminal = "TerminalTick", key = "KeyPress", space = "SpaceBar"
        case enter = "ReturnKey", delete = "DeleteKey"
    }

    func sample(for event: NSEvent) -> Sample? {
        guard self != .off, event.type == .keyDown, !event.isARepeat,
              event.modifierFlags.isDisjoint(with: [.command, .control]),
              let character = event.characters?.unicodeScalars.first else { return nil }
        let sample: Sample
        switch character.value {
        case 0x20: sample = .space
        case 0x03, 0x0A, 0x0D: sample = .enter
        case 0x08, 0x7F, 0xF728: sample = .delete
        case 0x09: sample = .key
        case 0xF700...0xF8FF: return nil // AppKit function and navigation keys
        default:
            guard !CharacterSet.controlCharacters.contains(character) else { return nil }
            sample = .key
        }
        return self == .terminal ? .terminal : sample
    }
}

final class KeyboardPlayer {
    static let shared = KeyboardPlayer()
    private var voices = [KeyboardSound.Sample: [AVAudioPlayer]]()

    // Prepare independent voices when the preference changes, outside the key event path.
    func prepare(_ style: KeyboardSound) {
        voices.removeAll()
        guard style != .off else { return }
        let samples: [KeyboardSound.Sample] = style == .terminal ? [.terminal] : [.key, .space, .enter, .delete]
        for sample in samples {
            guard let url = Bundle.main.url(forResource: sample.rawValue, withExtension: "wav") else { continue }
            voices[sample] = (0..<3).compactMap { _ in
                guard let player = try? AVAudioPlayer(contentsOf: url), player.prepareToPlay() else { return nil }
                return player
            }
        }
    }

    func play(_ sample: KeyboardSound.Sample, volume: Float) {
        guard volume > 0, let voice = voices[sample]?.first(where: { !$0.isPlaying }) else { return }
        voice.volume = volume
        voice.currentTime = 0
        voice.play()
    }
}
