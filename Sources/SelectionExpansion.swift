import Foundation

enum SelectionExpansion {
    private static let content = CharacterSet.whitespacesAndNewlines.inverted

    // All offsets are UTF-16, as used by NSTextView. Keep the original range so
    // shrinking can return to an exact caret or a hand-selected fragment.
    static func steps(in text: NSString, from selection: NSRange) -> [NSRange] {
        var result = [selection]
        guard let paragraph = paragraph(in: text, at: selection.location),
              NSMaxRange(selection) <= NSMaxRange(paragraph) else { return result }

        func append(_ range: NSRange) {
            guard let last = result.last, range.length > last.length else { return }
            if last.length == 0 || (range.location <= last.location && NSMaxRange(range) >= NSMaxRange(last)) {
                result.append(range)
            }
        }

        let sentence = sentence(in: text, paragraph: paragraph, at: selection.location)
        if let word = word(in: text, sentence: sentence, at: selection.location) { append(word) }
        append(sentence)
        append(paragraph)
        return result
    }

    // One hard return is part of the paragraph. Only a blank line separates two.
    private static func paragraph(in text: NSString, at index: Int) -> NSRange? {
        func line(at offset: Int) -> (start: Int, end: Int, next: Int)? {
            var start = 0, end = 0, next = 0
            text.getLineStart(&start, end: &next, contentsEnd: &end, for: NSRange(location: offset, length: 0))
            let line = NSRange(location: start, length: end - start)
            guard text.rangeOfCharacter(from: content, range: line).location != NSNotFound else { return nil }
            return (start, end, next)
        }
        guard index <= text.length, let current = line(at: index) else { return nil }
        var first = current, last = current
        while first.start > 0, let previous = line(at: first.start - 1) { first = previous }
        while last.next < text.length, let next = line(at: last.next) { last = next }
        return NSRange(location: first.start, length: last.end - first.start)
    }

    // Include closing punctuation. A decimal point or a dot inside a URL has no following space.
    private static let ending = try! NSRegularExpression(
        pattern: #"(?<![.!?…])[.!?…]+[\p{Pe}\p{Pf}"']*(?=\s|$)|[。！？]+[\p{Pe}\p{Pf}"']*"#
    )
    private static let abbreviations: Set<String> = [
        "mr.", "mrs.", "ms.", "dr.", "prof.", "e.g.", "i.e.", "hr.", "fru.", "f.eks.", "bl.a.", "dvs.", "ca.", "kl.", "nr."
    ]

    private static func sentence(in text: NSString, paragraph: NSRange, at index: Int) -> NSRange {
        let block = text.substring(with: paragraph)
        let source = block as NSString
        var start = 0
        var end = source.length
        ending.enumerateMatches(in: block, range: NSRange(location: 0, length: source.length)) { match, _, stop in
            guard let punctuation = match?.range else { return }
            let after = NSMaxRange(punctuation)
            if source.substring(with: punctuation) == "." {
                let prefix = NSRange(location: start, length: punctuation.location - start)
                let space = source.rangeOfCharacter(from: .whitespacesAndNewlines, options: .backwards, range: prefix)
                let tokenStart = space.location == NSNotFound ? start : NSMaxRange(space)
                let token = source.substring(with: NSRange(location: tokenStart, length: after - tokenStart))
                if abbreviations.contains(token.lowercased()) { return }
            }
            let rest = NSRange(location: after, length: source.length - after)
            let next = source.rangeOfCharacter(from: content, range: rest).location
            if next == NSNotFound || index - paragraph.location < next {
                end = after
                stop.pointee = true
            } else {
                start = next
            }
        }
        let range = NSRange(location: start, length: end - start)
        let first = source.rangeOfCharacter(from: content, range: range)
        let last = source.rangeOfCharacter(from: content, options: .backwards, range: range)
        return NSRange(location: paragraph.location + first.location, length: NSMaxRange(last) - first.location)
    }

    private static func word(in text: NSString, sentence: NSRange, at index: Int) -> NSRange? {
        var nearest: NSRange?
        var bestDistance = Int.max
        text.enumerateSubstrings(in: sentence, options: [.byWords, .localized, .substringNotRequired]) { _, word, _, stop in
            let distance = max(0, word.location - index, index - NSMaxRange(word))
            if distance < bestDistance || NSLocationInRange(index, word) {
                nearest = word
                bestDistance = distance
            }
            if index < NSMaxRange(word) { stop.pointee = true }
        }
        return nearest
    }
}
