import CoreGraphics
import Foundation

/// A parenthesized hanja gloss removed from recognized text. The Korean model
/// cannot read hanja and prints junk in their place (`명시하다(明示)` reads as
/// `명시하다(명기)`), and a gloss would also break exact answer matching.
struct OCRRemovedHanja: Equatable, Sendable {
    /// The word right before the parenthesis, where an undo puts it back.
    let preceding: String
    /// The hanja as the Chinese pass read them.
    let hanja: String
}

/// Hanja the Chinese pass read right after an opening parenthesis, in
/// full-image coordinates.
struct OCRHanjaRun: Equatable, Sendable {
    let text: String
    let boundingBox: CGRect
}

/// Finds parenthesized hanja and removes the Korean pass's reading of them.
/// Pure: Vision supplies the strings and boxes. Both passes misread around
/// hanja (a `）` read as `，`, junk holding its own `(`), so neither side
/// relies on balanced parentheses.
enum OCRHanjaParentheses {
    static func isIdeograph(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0xF900...0xFAFF:
            true
        default:
            false
        }
    }

    private static func isOpening(_ character: Character) -> Bool {
        character == "(" || character == "（"
    }

    private static func isClosing(_ character: Character) -> Bool {
        character == ")" || character == "）"
    }

    /// Ideograph runs that fill a parenthesis: right after an opening one and
    /// ending at a closing one or at the comma it is misread as (`（明示，`).
    /// The Chinese pass also turns Hangul into junk ideographs, which then
    /// run into more junk instead (`(판단 등이)` reads as `（世 mO`).
    static func hanjaRuns(in text: String) -> [Range<String.Index>] {
        var runs: [Range<String.Index>] = []
        var index = text.startIndex
        while index < text.endIndex {
            let start = text.index(after: index)
            guard isOpening(text[index]), start < text.endIndex else {
                index = text.index(after: index)
                continue
            }
            var end = start
            while end < text.endIndex, text[end].unicodeScalars.allSatisfy(isIdeograph) {
                end = text.index(after: end)
            }
            if end > start, end < text.endIndex, isClosing(text[end]) || text[end] == "," || text[end] == "，" {
                runs.append(start..<end)
            }
            index = end > start ? end : start
        }
        return runs
    }

    /// Spans from an opening parenthesis to the first closing one after it,
    /// parentheses included, never overlapping; an unclosed one is skipped.
    static func groups(in text: String) -> [Range<String.Index>] {
        var groups: [Range<String.Index>] = []
        var index = text.startIndex
        while let open = text[index...].firstIndex(where: isOpening) {
            guard let close = text[open...].firstIndex(where: isClosing) else { break }
            let next = text.index(after: close)
            groups.append(open..<next)
            index = next
        }
        return groups
    }

    /// The crop a run is re-read from: the run with half a line height of
    /// margin on every side, so its parentheses are in view, clamped to
    /// the image.
    static func rereadRegion(around box: CGRect) -> CGRect {
        let margin = box.height / 2
        return box
            .insetBy(dx: -margin, dy: -margin)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    /// Real hanja read the same from their own crop; Hangul the Chinese
    /// model turned into ideographs comes back different or not at all
    /// (`是利号` → `号号`, `量` → nothing).
    static func isConfirmed(_ run: OCRHanjaRun, byRereading texts: [String]) -> Bool {
        texts.contains { text in
            hanjaRuns(in: text).contains { text[$0] == run.text }
        }
    }

    /// The hanja run whose center lies inside a group's box, if any.
    static func hanja(inside box: CGRect, runs: [OCRHanjaRun]) -> String? {
        runs.first { box.contains(CGPoint(x: $0.boundingBox.midX, y: $0.boundingBox.midY)) }?.text
    }

    /// `text` without `glosses`. Each goes with the whitespace before it
    /// (`명시하다 (明示)`), and with the whitespace after it when a suffix
    /// follows (`주저(躊躇) 하다`), so the word it sat in closes up again.
    static func removing(
        _ glosses: [(range: Range<String.Index>, hanja: String)],
        from text: String
    ) -> (text: String, removed: [OCRRemovedHanja]) {
        guard !glosses.isEmpty else { return (text, []) }
        var result = ""
        var removed: [OCRRemovedHanja] = []
        var cursor = text.startIndex
        for gloss in glosses.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) where gloss.range.lowerBound >= cursor {
            var end = gloss.range.lowerBound
            while end > cursor, text[text.index(before: end)].isWhitespace {
                end = text.index(before: end)
            }
            result += text[cursor..<end]
            removed.append(OCRRemovedHanja(preceding: lastWord(of: result), hanja: gloss.hanja))
            cursor = gloss.range.upperBound
            let afterSpace = text[cursor...].firstIndex { !$0.isWhitespace } ?? text.endIndex
            if afterSpace > cursor, OCRMeaningPieces.opensWithWrapSuffix(String(text[afterSpace...])) {
                cursor = afterSpace
            }
        }
        result += text[cursor...]
        return (result, removed)
    }

    private static func lastWord(of text: String) -> String {
        let word = text.split(whereSeparator: \.isWhitespace).last ?? ""
        return String(word.split(whereSeparator: { ",，;".contains($0) }).last ?? "")
    }
}
