import AppKit
import XCTest
@testable import Edit

@MainActor
final class FileHandlingTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }

    func testShiftJISAutosaveRejectsSubstitutionsAndPreservesOriginalBytes() throws {
        let url = try temporaryDirectory().appendingPathComponent("notes.txt")
        let bytes = try XCTUnwrap("日本語".data(using: .shiftJIS))
        try bytes.write(to: url)
        let doc = PlainTextDocument()
        defer { doc.close() }
        doc.fileURL = url
        doc.file = try PlainTextFile.decode(bytes) { _ in .shiftJIS }
        for character in ["\u{2212}", "\u{301C}"] {
            doc.file.text = "日本語" + character
            XCTAssertThrowsError(try doc.writeSafely(to: url, ofType: "public.plain-text",
                                                       for: .autosaveInPlaceOperation)) {
                guard case PlainTextFile.FileProblem.unrepresentable = $0 else { return XCTFail("\($0)") }
            }
            XCTAssertEqual(try Data(contentsOf: url), bytes)
            XCTAssertTrue(doc.file.text.hasSuffix(character))
        }
        doc.file.text = "日本語の文章"
        try doc.writeSafely(to: url, ofType: "public.plain-text", for: .saveOperation)
        XCTAssertEqual(try Data(contentsOf: url), doc.file.text.data(using: .shiftJIS))
    }

    func testLegacyEncodingCannotNormalizeDecomposedTextOnSave() {
        let file = PlainTextFile(text: "Cafe\u{301}", encoding: .windowsCP1252)
        XCTAssertThrowsError(try file.data())
    }

    func testBOMLessJapaneseCanBeChosenInBothWidthsAndByteOrders() throws {
        let text = "日本語の文章です。\n"
        for encoding: String.Encoding in [.utf16LittleEndian, .utf16BigEndian, .utf32LittleEndian, .utf32BigEndian] {
            let bytes = try XCTUnwrap(text.data(using: encoding))
            var prompted = false
            let file = try PlainTextFile.decode(bytes) { previews in
                prompted = true
                XCTAssertEqual(previews.first { $0.encoding == encoding }?.text, text)
                return encoding
            }
            XCTAssertTrue(prompted)
            XCTAssertEqual(file.text, text)
            XCTAssertEqual(file.encoding, encoding)
            XCTAssertEqual(try file.data(), bytes)
        }
    }

    func testTerminalBellSurvivesSavingAndReopening() throws {
        for encoding: String.Encoding in [.utf8, .windowsCP1252, .utf16LittleEndian] {
            let file = PlainTextFile(text: "café\u{7}\n", encoding: encoding)
            let bytes = try file.data()
            let reopened = try PlainTextFile.decode(bytes) { _ in encoding }
            XCTAssertEqual(reopened.text, file.text)
            XCTAssertEqual(try reopened.data(), bytes)
        }
    }

    func testUnsupportedControlsCannotReplaceExistingFileDuringCopy() async throws {
        let url = try temporaryDirectory().appendingPathComponent("existing.txt")
        let original = Data("existing".utf8)
        try original.write(to: url)
        let doc = PlainTextDocument()
        defer { doc.close() }
        for control in 0..<7 {
            doc.file.text = "part" + String(UnicodeScalar(control)!) + "end"
            XCTAssertThrowsError(try doc.data(ofType: "public.plain-text"))
            do {
                try await doc.writeUTF8Copy(to: url)
                XCTFail("Copy accepted control \(control)")
            } catch PlainTextFile.FileProblem.binaryControl {}
            XCTAssertEqual(try Data(contentsOf: url), original)
        }
    }

    func testPreviewsStayBoundedAcrossSplitMultibyteCharactersAndValidateTheTail() throws {
        // Use an explicit EUC-JP sequence to place the first byte of a two-byte character on the boundary.
        var data = Data([0xC6, 0xFC])
        data.append(Data(repeating: 0x61, count: PlainTextFile.previewByteLimit - 3))
        data.append(contentsOf: [0xC6, 0xFC])
        data.append(Data(repeating: 0x61, count: 100_000))
        let previews = PlainTextFile.encodingPreviews(data)
        let preview = try XCTUnwrap(previews.first { $0.encoding == .japaneseEUC })
        XCTAssertEqual(preview.text, "日" + String(repeating: "a", count: 239))
        let file = try PlainTextFile.decode(data) { _ in .japaneseEUC }
        XCTAssertEqual(try file.data(), data)

        data.append(0xFF)
        let incomplete = PlainTextFile.encodingPreviews(data)
        XCTAssertEqual(incomplete.map(\.encoding), previews.map(\.encoding))
        XCTAssertEqual(incomplete.map(\.text), previews.map(\.text))
        XCTAssertThrowsError(try PlainTextFile.decode(data) { _ in .japaneseEUC })
    }

    func testLargeSynchronousReadKeepsTheNativeEncodingChooserResponsive() throws {
        let doc = PlainTextDocument()
        defer { doc.close() }
        var selected = false
        let text = String(repeating: "日本語の文章です。", count: 1000) + "\n"
        let bytes = try XCTUnwrap(text.data(using: .utf32BigEndian))
        func popup(in view: NSView) -> NSPopUpButton? {
            if let popup = view as? NSPopUpButton { return popup }
            for child in view.subviews {
                if let found = popup(in: child) { return found }
            }
            return nil
        }
        let target = ClosureTarget {
            guard !selected, let content = NSApp.modalWindow?.contentView,
                  let popup = popup(in: content) else { return }
            let title = String.localizedName(of: .utf32BigEndian)
            XCTAssertNotNil(popup.item(withTitle: title))
            popup.selectItem(withTitle: title)
            selected = true
            NSApp.stopModal(withCode: .alertFirstButtonReturn)
        }
        let timer = Timer(timeInterval: 0.02, target: target, selector: #selector(ClosureTarget.performAction),
                          userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .modalPanel)
        defer { timer.invalidate() }

        try doc.read(from: bytes, ofType: "public.plain-text")
        XCTAssertTrue(selected)
        XCTAssertEqual(doc.file.text, text)
        XCTAssertEqual(try doc.data(ofType: "public.plain-text"), bytes)
    }

    func testCopyProtectsOpenFilesAndAliasesAndPreservesTheDocumentEncoding() async throws {
        let directory = try temporaryDirectory()
        let source = directory.appendingPathComponent("draft.md")
        let other = directory.appendingPathComponent("other.org")
        let symlink = directory.appendingPathComponent("link.txt")
        let hardLink = directory.appendingPathComponent("hardlink.txt")
        let bytes = Data([0xE9])
        try bytes.write(to: source)
        try Data("other".utf8).write(to: other)
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: source)
        try FileManager.default.linkItem(at: source, to: hardLink)
        let (opened, _) = try await NSDocumentController.shared.openDocument(withContentsOf: other, display: false)
        defer { opened.close() }
        let doc = PlainTextDocument()
        defer { doc.close() }
        doc.fileURL = source
        doc.file = PlainTextFile(text: "é 🍎", encoding: .windowsCP1252)
        for url in [source, symlink, hardLink, other] {
            do {
                try await doc.writeUTF8Copy(to: url)
                XCTFail("Overwrote \(url.lastPathComponent)")
            } catch PlainTextFile.FileProblem.openCopyDestination {}
        }
        XCTAssertEqual(doc.suggestedCopyName, "draft UTF-8.md")
        let copy = directory.appendingPathComponent(doc.suggestedCopyName)
        try await doc.writeUTF8Copy(to: copy)
        XCTAssertEqual(try Data(contentsOf: copy), Data(doc.file.text.utf8))
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        XCTAssertEqual(try Data(contentsOf: other), Data("other".utf8))
        XCTAssertEqual(doc.fileURL, source)
        XCTAssertEqual(doc.file.encoding, .windowsCP1252)
    }
}
