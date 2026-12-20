import Foundation

struct PlainTextFile {
    var text = ""
    var encoding = String.Encoding.utf8
    var signature = Data()
    var newline = "\n"

    private static let signatures: [(bytes: [UInt8], encoding: String.Encoding)] = [
        ([0xFF, 0xFE, 0, 0], .utf32LittleEndian), ([0, 0, 0xFE, 0xFF], .utf32BigEndian),
        ([0xEF, 0xBB, 0xBF], .utf8), ([0xFF, 0xFE], .utf16LittleEndian), ([0xFE, 0xFF], .utf16BigEndian)
    ]
    private static let wideEncodings: [String.Encoding] = [
        .utf16LittleEndian, .utf16BigEndian, .utf32LittleEndian, .utf32BigEndian
    ]
    static let previewByteLimit = 4096

    struct EncodingPreview {
        let encoding: String.Encoding
        let text: String
    }

    // Reject the same binary controls on every read, normal save, and UTF-8 export.
    // BEL is ordinary content in terminal transcripts.
    private static func isText(_ value: String) -> Bool {
        !value.unicodeScalars.contains { $0.value < 7 }
    }

    private static func exactText(_ bytes: Data, using encoding: String.Encoding) -> String? {
        guard let value = String(data: bytes, encoding: encoding), isText(value),
              value.data(using: encoding) == bytes else { return nil }
        return value
    }

    static func encodingPreviews(_ data: Data) -> [EncodingPreview] {
        let sample = Data(data.prefix(previewByteLimit))
        let legacy: [String.Encoding] = [.windowsCP1252, .isoLatin1, .macOSRoman, .shiftJIS, .japaneseEUC]
        let choices = (sample.contains(0) ? [] : legacy) + wideEncodings
        return choices.compactMap { encoding in
            // A sample may end partway through a character, including a UTF-16 surrogate pair.
            let trimLimit = data.count > sample.count ? 3 : 0
            for trim in 0...trimLimit where trim < sample.count {
                if let value = exactText(Data(sample.dropLast(trim)), using: encoding) {
                    return EncodingPreview(encoding: encoding, text: String(value.prefix(240)))
                }
            }
            return nil
        }
    }

    static func decode(_ data: Data, preferredEncoding: String.Encoding? = nil,
                       chooseEncoding: ([EncodingPreview]) throws -> String.Encoding) throws -> Self {
        func document(_ value: String, _ encoding: String.Encoding, signature: Data = Data()) -> Self {
            let first = value.first { $0 == "\r\n" || $0 == "\r" || $0 == "\n" }
            return Self(text: value, encoding: encoding, signature: signature, newline: first.map(String.init) ?? "\n")
        }
        if let marker = signatures.first(where: { data.starts(with: $0.bytes) }) {
            guard let value = exactText(Data(data.dropFirst(marker.bytes.count)), using: marker.encoding) else {
                throw FileProblem.unreadable
            }
            return document(value, marker.encoding, signature: Data(marker.bytes))
        }
        if data.contains(0) {
            if let guess = unsignedUnicodeEncoding(data), let value = exactText(data, using: guess) {
                return document(value, guess)
            }
        } else if let value = String(data: data, encoding: .utf8) {
            guard isText(value) else { throw FileProblem.binary }
            return document(value, .utf8)
        }
        if let preferredEncoding, let value = exactText(data, using: preferredEncoding) {
            return document(value, preferredEncoding)
        }
        let previews = encodingPreviews(data)
        guard !previews.isEmpty else { throw FileProblem.binary }
        let encoding = try chooseEncoding(previews)
        guard previews.contains(where: { $0.encoding == encoding }),
              let value = exactText(data, using: encoding) else { throw FileProblem.unreadable }
        return document(value, encoding)
    }

    private static func unsignedUnicodeEncoding(_ data: Data) -> String.Encoding? {
        let sample = Array(data.prefix(previewByteLimit))
        for (width, little, big) in [(4, String.Encoding.utf32LittleEndian, String.Encoding.utf32BigEndian),
                                     (2, .utf16LittleEndian, .utf16BigEndian)] where data.count % width == 0 {
            let count = sample.count / width
            guard count > 0 else { continue }
            for (lane, encoding) in [(0, little), (width - 1, big)] {
                let matches = (0..<count).filter { index in
                    let start = index * width
                    return sample[start + lane] != 0 && (0..<width).allSatisfy {
                        $0 == lane || sample[start + $0] == 0
                    }
                }.count
                if matches > count / 2 { return encoding }
            }
        }
        return nil
    }

    func data() throws -> Data {
        guard Self.isText(text) else { throw FileProblem.binaryControl }
        if encoding == .utf8 { return signature + Data(text.utf8) }
        guard let body = text.data(using: encoding, allowLossyConversion: false),
              let reopened = String(data: body, encoding: encoding),
              reopened.utf8.elementsEqual(text.utf8) else {
            throw FileProblem.unrepresentable(String.localizedName(of: encoding))
        }
        return signature + body
    }

    enum FileProblem: LocalizedError {
        case binary, binaryControl, unreadable, unrepresentable(String), openCopyDestination
        var errorDescription: String? {
            switch self {
            case .binary: return "This file appears to contain binary data."
            case .binaryControl: return "Remove control characters U+0000 through U+0006 before saving this text file."
            case .unreadable: return "The selected encoding could not read this file without changing its contents."
            case .unrepresentable(let name): return "Some characters cannot be saved using \(name). Use File → Save a UTF-8 Copy to keep all characters."
            case .openCopyDestination: return "Choose a different file for the UTF-8 copy. This file is already open for editing."
            }
        }
    }
}
