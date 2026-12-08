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

    static func joined(_ pieces: [OCRMeaningPiece]) -> String {
        pieces.map(\.text).joined(separator: " ")
    }
}
