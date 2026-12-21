import XCTest
@testable import Edit

final class SelectionExpansionTests: XCTestCase {
    private func selections(_ string: String, at needle: String, offset: Int = 0,
                            file: StaticString = #filePath, line: UInt = #line) -> [String] {
        let text = string as NSString
        let hit = text.range(of: needle)
        guard hit.location != NSNotFound else { XCTFail("Missing test text", file: file, line: line); return [] }
        let caret = NSRange(location: hit.location + offset, length: 0)
        return SelectionExpansion.steps(in: text, from: caret).dropFirst().map { text.substring(with: $0) }
    }

    func testBlankLinesSeparateParagraphsButSingleReturnsDoNot() {
        for newline in ["\n", "\r", "\r\n"] {
            let sentence = "Så spiser vi" + newline + "rødgrød med fløde."
            let paragraph = "  Først kaffe! " + sentence + "  Mere?"
            let text = ["Before", "", paragraph, " \t", "After"].joined(separator: newline)
            XCTAssertEqual(selections(text, at: "rødgrød", offset: 2), ["rødgrød", sentence, paragraph])
            XCTAssertEqual(selections(text, at: "kaffe"), ["kaffe", "Først kaffe!", paragraph])
            XCTAssertEqual(selections(text, at: "Mere"), ["Mere", "Mere?", paragraph])
            XCTAssertTrue(selections(text, at: " \t").isEmpty)
            XCTAssertEqual(selections(text, at: "After", offset: 5), ["After"])
        }
    }

    func testPunctuationQuotesAbbreviationsAndUnfinishedSentences() {
        let text = "Dr. Green paid 3.14 kr for tea.  “Was it good?!”  Last thought"
        XCTAssertEqual(selections(text, at: "Green"), ["Green", "Dr. Green paid 3.14 kr for tea.", text])
        XCTAssertEqual(selections(text, at: "good"), ["good", "“Was it good?!”", text])
        XCTAssertEqual(selections(text, at: "thought", offset: 7), ["thought", "Last thought", text])
        let danish = "Vi ses kl. 12. Så går vi."
        XCTAssertEqual(selections(danish, at: "12"), ["12", "Vi ses kl. 12.", danish])
    }

    func testUnicodeWhitespaceAndIdenticalLevels() {
        let text = "🍎 Cafe\u{301} er godt."
        XCTAssertEqual(selections(text, at: "Cafe\u{301}", offset: 2), ["Cafe\u{301}", text])
        XCTAssertEqual(selections("Words here.", at: "."), ["here", "Words here."])
        XCTAssertTrue(selections("a\n\nb", at: "\n\n", offset: 1).isEmpty)
        XCTAssertTrue(selections("End\n", at: "End", offset: 4).isEmpty)
        XCTAssertEqual(SelectionExpansion.steps(in: "", from: NSRange(location: 0, length: 0)), [NSRange(location: 0, length: 0)])
    }

    func testExistingSelectionsOnlyGrow() {
        let text: NSString = "First word. Second sentence.\n\nNext."
        func expanded(_ fragment: String) -> [String] {
            SelectionExpansion.steps(in: text, from: text.range(of: fragment)).map { text.substring(with: $0) }
        }
        XCTAssertEqual(expanded("irs"), ["irs", "First", "First word.", "First word. Second sentence."])
        XCTAssertEqual(expanded("First word"), ["First word", "First word.", "First word. Second sentence."])
        XCTAssertEqual(expanded("word. Second"), ["word. Second", "First word. Second sentence."])
        XCTAssertEqual(expanded("sentence.\n\nNext"), ["sentence.\n\nNext"])
    }
}
