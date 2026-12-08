import CoreGraphics
import XCTest
@testable import Vocab

final class OCRMeaningWrapJoinTests: XCTestCase {
    func testWrappedSuffixJoinsWithoutSpaceInNumberedRows() throws {
        let output = try OCRVocabularyFormatter.format([
            token("0001", x: 0.05, y: 0.80),
            token("issue", x: 0.15, y: 0.80),
            token("일, 문제, 중요", x: 0.30, y: 0.80, width: 0.15),
            token("하다, 물질", x: 0.30, y: 0.78, width: 0.10)
        ])

        XCTAssertEqual(output, "0001-issue-일, 문제, 중요하다, 물질")
    }

    func testWrappedSuffixJoinsWithoutSpaceInUnnumberedRows() throws {
        let output = try OCRVocabularyFormatter.format([
            token("quiet", x: 0.05, y: 0.80, width: 0.08),
            token("조용", x: 0.05, y: 0.775, width: 0.05),
            token("히", x: 0.05, y: 0.755, width: 0.03)
        ])

        XCTAssertEqual(output, "quiet\t조용히")
    }

    func testRealSpacesAndItemBoundariesSurvive() {
        let cases: [(pieces: [OCRMeaningPiece], expected: String)] = [
            // Same printed line: the space is real even before a suffix word.
            ([piece("중요"), piece("하다")], "중요 하다"),
            // A wrap before an ordinary word keeps its space.
            ([piece("널리"), piece("알려진", wraps: true)], "널리 알려진"),
            // A wrap after a comma starts the next item.
            ([piece("문제,"), piece("하다", wraps: true)], "문제, 하다"),
            // A wrap after a closing parenthesis is not mid-word.
            ([piece("(일을)"), piece("한 번", wraps: true)], "(일을) 한 번"),
            ([piece("가능"), piece("성,", wraps: true), piece("확률")], "가능성, 확률"),
            ([piece("과학"), piece("적인 방법", wraps: true)], "과학적인 방법")
        ]

        for (pieces, expected) in cases {
            XCTAssertEqual(OCRMeaningPieces.joined(pieces), expected)
        }
    }

    func testWrapJoinIndicesNameEveryAutomaticJoin() {
        let pieces = [piece("중요"), piece("하다,", wraps: true), piece("필수"), piece("적", wraps: true)]

        XCTAssertEqual(OCRMeaningPieces.wrapJoinIndices(in: pieces), [1, 3])
    }

    private func piece(_ text: String, wraps: Bool = false) -> OCRMeaningPiece {
        OCRMeaningPiece(text: text, startsNewLine: wraps, evidence: .none)
    }

    private func token(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat = 0.06) -> OCRTextToken {
        OCRTextToken(text: text, boundingBox: CGRect(x: x, y: y, width: width, height: 0.015))
    }
}
