import Foundation

/// What Vision reported about one token beyond its chosen text. Review uses
/// it to point at likely misreads; it never changes the recognized text.
struct OCRTokenEvidence: Equatable, Sendable {
    /// Vision's confidence in the chosen text (0...1); nil for tokens that did
    /// not come from Vision.
    var confidence: Float?
    /// Next-best readings, best first, never the chosen text: Vision's own
    /// candidates and the readings that lost a tile vote.
    var alternatives: [String]
    /// The mixed Korean+English pass's reading of a Latin span the
    /// English-only pass read differently.
    var otherPassReading: String?
    /// Share of tile readings that agreed with the chosen text (1 is
    /// unanimous); nil when the page was not re-read in tiles.
    var voteShare: Double?
    /// Hanja glosses removed from the text, which review lists with an undo.
    var removedHanja: [OCRRemovedHanja] = []

    static let none = OCRTokenEvidence(confidence: nil, alternatives: [], otherPassReading: nil, voteShare: nil)
}

/// One printed piece of a meaning in reading order.
struct OCRMeaningPiece: Equatable, Sendable {
    let text: String
    /// True when the piece starts a printed line below the previous piece,
    /// i.e. the meaning wrapped before it.
    let startsNewLine: Bool
    let evidence: OCRTokenEvidence
}

/// The evidence behind one output line of the OCR text, in the same order.
struct OCRRowEvidence: Equatable, Sendable {
    let term: String
    let termEvidence: OCRTokenEvidence
    let meaningPieces: [OCRMeaningPiece]
}

enum OCRMeaningPieces {
    /// Reading-order pieces of a meaning laid out as printed lines. Tiled
    /// recognition can report one piece twice with shifted boxes; a dropped
    /// duplicate that began a line hands its line break to the next piece.
    static func pieces<Token>(
        fromLines lines: [[Token]],
        text: (Token) -> String,
        evidence: (Token) -> OCRTokenEvidence
    ) -> [OCRMeaningPiece] {
        var seen: Set<String> = []
        var pieces: [OCRMeaningPiece] = []
        var hasPendingLineBreak = false
        for (lineIndex, line) in lines.enumerated() {
            for (tokenIndex, token) in line.enumerated() {
                let startsNewLine = hasPendingLineBreak || (lineIndex > 0 && tokenIndex == 0)
                guard seen.insert(text(token)).inserted else {
                    hasPendingLineBreak = startsNewLine
                    continue
                }
                hasPendingLineBreak = false
                pieces.append(
                    OCRMeaningPiece(text: text(token), startsNewLine: startsNewLine && !pieces.isEmpty, evidence: evidence(token))
                )
            }
        }
        return pieces
    }

    /// Pieces joined with a space, except where a printed line wrap split a
    /// word before its Korean suffix (`중요` / `하다` → `중요하다`).
    static func joined(_ pieces: [OCRMeaningPiece]) -> String {
        let wrapJoins = Set(wrapJoinIndices(in: pieces))
        var text = ""
        for (index, piece) in pieces.enumerated() {
            if index > 0, !wrapJoins.contains(index) {
                text += " "
            }
            text += piece.text
        }
        return text
    }

    /// Indices of pieces joined to the previous piece without a space. The
    /// previous piece must end in a Hangul syllable (not a `,` closing an
    /// item) and the wrapped piece must open with a closed list of suffixes
    /// and endings, so real spaces such as `널리 알려진` survive.
    static func wrapJoinIndices(in pieces: [OCRMeaningPiece]) -> [Int] {
        pieces.indices.dropFirst().filter { index in
            let piece = pieces[index]
            guard piece.startsNewLine,
                  let last = pieces[index - 1].text.unicodeScalars.last,
                  isHangulSyllable(last) else {
                return false
            }
            return wrapSuffixes.contains(leadingWord(of: piece.text))
        }
    }

    /// Words that only continue the word before them when a meaning wraps
    /// mid-word; a reviewer sees every join and can undo it.
    static let wrapSuffixes: Set<String> = [
        "하다", "한", "할", "함", "해", "하는", "하게", "하여", "하기", "했다",
        "히", "되다", "된", "될", "됨", "되는", "되게",
        "적", "적인", "적으로", "스럽다", "스러운", "스럽게", "스레",
        "롭다", "로운", "롭게", "시키다", "시킨", "시키는",
        "화", "화하다", "화된", "성", "감"
    ]

    /// Whether `text` opens with a word that only continues the one before it.
    static func opensWithWrapSuffix(_ text: String) -> Bool {
        wrapSuffixes.contains(leadingWord(of: text))
    }

    private static func leadingWord(of text: String) -> String {
        let word = text.prefix { !$0.isWhitespace && $0 != "," && $0 != "，" && $0 != "(" && $0 != "（" }
        return String(word).trimmingCharacters(in: CharacterSet(charactersIn: ");）·."))
    }

    private static func isHangulSyllable(_ scalar: Unicode.Scalar) -> Bool {
        (0xAC00...0xD7A3).contains(scalar.value)
    }
}
