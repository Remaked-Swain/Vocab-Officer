import CoreGraphics
import XCTest
@testable import Vocab

final class OCRHanjaParenthesesTests: XCTestCase {
    func testGroupsRunToTheFirstClosingParenthesisEvenAroundMisreadJunk() {
        let text = "명시하다(명기), 문제（김물）, 발행(3(구)하다, 쟁점(9"
        let groups = OCRHanjaParentheses.groups(in: text).map { String(text[$0]) }

        XCTAssertEqual(groups, ["(명기)", "（김물）", "(3(구)"], "an unclosed group is never removed")
    }

    func testHanjaRunsStartRightAfterAnOpeningParenthesisEvenWhenItNeverCloses() {
        // The Chinese pass read the first `）` as `，` and Hangul as junk ideographs.
        let text = "人部口（明示，对型号口（指定）(논의의)（世 mO（流"
        let runs = OCRHanjaParentheses.hanjaRuns(in: text).map { String(text[$0]) }

        XCTAssertEqual(runs, ["明示", "指定"], "a run into junk or the end of the line is no gloss")
    }

    func testRunMatchesTheGroupHoldingItsCenter() {
        let runs = [OCRHanjaRun(text: "明示", boundingBox: CGRect(x: 0.258, y: 0.70, width: 0.037, height: 0.03))]

        XCTAssertEqual(OCRHanjaParentheses.hanja(inside: CGRect(x: 0.245, y: 0.69, width: 0.057, height: 0.05), runs: runs), "明示")
        XCTAssertNil(OCRHanjaParentheses.hanja(inside: CGRect(x: 0.396, y: 0.69, width: 0.061, height: 0.05), runs: runs))
    }

    func testRemovingGlossesKeepsTheTextAroundThemAndRecordsWhereTheyWere() {
        let text = "명시하다(명기), 지정하다(1), 발행 (315)하다, 주저(1흡) 하다"
        let groups = OCRHanjaParentheses.groups(in: text)
        let glosses = zip(groups, ["明示", "指定", "發行", "躊躇"]).map { (range: $0, hanja: $1) }

        let result = OCRHanjaParentheses.removing(glosses, from: text)

        XCTAssertEqual(result.text, "명시하다, 지정하다, 발행하다, 주저하다")
        XCTAssertEqual(result.removed, [
            OCRRemovedHanja(preceding: "명시하다", hanja: "明示"),
            OCRRemovedHanja(preceding: "지정하다", hanja: "指定"),
            OCRRemovedHanja(preceding: "발행", hanja: "發行"),
            OCRRemovedHanja(preceding: "주저", hanja: "躊躇")
        ])
    }

    func testSpaceAfterARemovedGlossStaysBeforeAWholeWord() {
        let text = "명시하다(명기) 지정하다"
        let glosses = OCRHanjaParentheses.groups(in: text).map { (range: $0, hanja: "明示") }

        XCTAssertEqual(OCRHanjaParentheses.removing(glosses, from: text).text, "명시하다 지정하다")
    }

    func testTextWithoutGlossesIsUnchanged() {
        let text = "(논의의) 문제"

        XCTAssertEqual(OCRHanjaParentheses.removing([], from: text).text, text)
    }
}
