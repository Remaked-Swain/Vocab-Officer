import CoreGraphics
import XCTest
@testable import Vocab

final class OCRRecognitionEvidenceTests: XCTestCase {
    func testEnglishPassRecordsTheMixedPassReadingItDisagreedWith() throws {
        let mixed = [line("aitch", x: 0.10, y: 0.80), line("ditto", x: 0.10, y: 0.60)]
        let latin = [line("ditch", x: 0.10, y: 0.80), line("ditto", x: 0.10, y: 0.60)]

        let merged = OCRRecognitionMerger.replacingLatinTokens(in: mixed, with: latin)
        let byText = Dictionary(uniqueKeysWithValues: merged.map { ($0.token.text, $0.token.evidence) })

        XCTAssertEqual(byText["ditch"]?.otherPassReading, "aitch")
        XCTAssertNil(byText["ditto"]?.otherPassReading, "agreeing passes record no disagreement")
    }

    func testVoteRecordsAgreementShareAndLosingReadingsFirstAmongAlternatives() throws {
        let passes = [
            [line("hide", x: 0.10, y: 0.50, confidence: 0.9, alternatives: ["hida"])],
            [line("hicle", x: 0.10, y: 0.50, confidence: 0.4)],
            [line("hide", x: 0.10, y: 0.50, confidence: 0.7)]
        ]

        let token = try XCTUnwrap(OCRRecognitionMerger.voted(passes).first)

        XCTAssertEqual(token.text, "hide")
        XCTAssertEqual(token.evidence.voteShare ?? 0, 2.0 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(token.evidence.confidence ?? 0, 0.8, accuracy: 0.0001)
        XCTAssertEqual(token.evidence.alternatives, ["hicle", "hida"])
    }

    func testNumberedRowEvidenceFollowsOutputLinesAndMarksMeaningWraps() throws {
        let result = try OCRVocabularyFormatter.formatPagesWithDiagnostics([[
            token("0001", x: 0.05, y: 0.80),
            token("issue", x: 0.15, y: 0.80, confidence: 0.4, alternatives: ["lssue"]),
            token("일, 문제, 중요", x: 0.30, y: 0.80, width: 0.15),
            token("하다, 물질", x: 0.30, y: 0.78, width: 0.10),
            token("0002", x: 0.05, y: 0.70),
            token("adopt", x: 0.15, y: 0.70),
            token("채택하다", x: 0.30, y: 0.70)
        ]])

        XCTAssertEqual(result.text.split(separator: "\n").count, result.rows.count)
        let issue = try XCTUnwrap(result.rows.first)
        XCTAssertEqual(issue.term, "issue")
        XCTAssertEqual(issue.termEvidence.confidence, 0.4)
        XCTAssertEqual(issue.termEvidence.alternatives, ["lssue"])
        XCTAssertEqual(issue.meaningPieces.map(\.text), ["일, 문제, 중요", "하다, 물질"])
        XCTAssertEqual(issue.meaningPieces.map(\.startsNewLine), [false, true])
        XCTAssertEqual(result.rows.last?.meaningPieces.map(\.startsNewLine), [false])
    }

    func testUnnumberedRowEvidenceKeepsSameLinePiecesUnbroken() throws {
        let result = try OCRVocabularyFormatter.formatPagesWithDiagnostics([[
            token("well-known", x: 0.05, y: 0.80, width: 0.10),
            token("널리", x: 0.20, y: 0.80, width: 0.04),
            token("알려진", x: 0.25, y: 0.80, width: 0.06),
            token("impair", x: 0.05, y: 0.70, width: 0.08),
            token("손상시키다,", x: 0.05, y: 0.675, width: 0.10),
            token("악화시키다", x: 0.05, y: 0.655, width: 0.10)
        ]])

        XCTAssertEqual(result.rows.map(\.term), ["well-known", "impair"])
        XCTAssertEqual(result.rows[0].meaningPieces.map(\.startsNewLine), [false, false])
        XCTAssertEqual(result.rows[1].meaningPieces.map(\.startsNewLine), [false, true])
    }

    func testDroppedDuplicatePieceHandsItsLineBreakToTheNextPiece() {
        let pieces = OCRMeaningPieces.pieces(
            fromLines: [["가다"], ["가다", "오다"]],
            text: { $0 },
            evidence: { _ in .none }
        )

        XCTAssertEqual(pieces.map(\.text), ["가다", "오다"])
        XCTAssertEqual(pieces.map(\.startsNewLine), [false, true])
    }

    private func line(
        _ text: String,
        x: Double,
        y: Double,
        confidence: Float = 1,
        alternatives: [String] = []
    ) -> RecognizedLine {
        RecognizedLine(
            token: OCRTextToken(
                text: text,
                boundingBox: CGRect(x: x, y: y, width: 0.05, height: 0.015),
                evidence: OCRTokenEvidence(
                    confidence: confidence,
                    alternatives: alternatives,
                    otherPassReading: nil,
                    voteShare: nil
                )
            ),
            confidence: confidence,
            isUpright: true
        )
    }

    private func token(
        _ text: String,
        x: CGFloat,
        y: CGFloat,
        width: CGFloat = 0.06,
        confidence: Float? = nil,
        alternatives: [String] = []
    ) -> OCRTextToken {
        OCRTextToken(
            text: text,
            boundingBox: CGRect(x: x, y: y, width: width, height: 0.015),
            evidence: OCRTokenEvidence(
                confidence: confidence,
                alternatives: alternatives,
                otherPassReading: nil,
                voteShare: nil
            )
        )
    }
}
