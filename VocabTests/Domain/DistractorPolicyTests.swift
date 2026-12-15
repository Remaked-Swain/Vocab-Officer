import Foundation
import XCTest
@testable import Vocab

final class DistractorPolicyTests: XCTestCase {
    private let selector = DistractorSelector()

    func testSurfaceFormClassifiesKoreanEndingsAndEnglishSuffixes() {
        XCTAssertEqual(ChoiceSurfaceForm(classifying: "포기하다"), .predicate)
        XCTAssertEqual(ChoiceSurfaceForm(classifying: "~을 버리다 (습관)"), .predicate)
        XCTAssertEqual(ChoiceSurfaceForm(classifying: "중요한"), .adnominal)
        XCTAssertEqual(ChoiceSurfaceForm(classifying: "경제적인"), .adnominal)
        XCTAssertEqual(ChoiceSurfaceForm(classifying: "천천히"), .adverbial)
        XCTAssertEqual(ChoiceSurfaceForm(classifying: "사과(과일)"), .nominal)
        XCTAssertEqual(ChoiceSurfaceForm(classifying: "quickly"), .adverbial)
        XCTAssertEqual(ChoiceSurfaceForm(classifying: "abandonment"), .nominal)
        XCTAssertEqual(ChoiceSurfaceForm(classifying: "dangerous"), .adnominal)
        XCTAssertEqual(ChoiceSurfaceForm(classifying: "realize"), .predicate)
        XCTAssertEqual(ChoiceSurfaceForm(classifying: "give up"), .phrase)
        XCTAssertEqual(ChoiceSurfaceForm(classifying: "   "), .unclassified)
    }

    func testSimilarCandidatesAreChosenBeforeDissimilarOnes() {
        let target = koreanCandidate("포기하다")
        let similar = ["거절하다", "허락하다", "요구하다"].map { koreanCandidate($0) }
        let dissimilar = ["사과", "아름다운 풍경의 큰 산", "천천히", "책상", "의자", "빨리"].map { koreanCandidate($0) }

        for index in 0..<20 {
            let chosen = selector.distractors(
                for: target,
                from: [target] + dissimilar + similar,
                seed: "session-\(index)"
            )
            XCTAssertEqual(Set(chosen.map(\.label)), Set(similar.map(\.label)))
        }
    }

    func testDissimilarCandidatesFillWhenSimilarOnesRunOut() {
        let target = koreanCandidate("포기하다")
        let similar = koreanCandidate("거절하다")
        let pool = [target, similar, koreanCandidate("사과"), koreanCandidate("책상"), koreanCandidate("천천히")]

        let chosen = selector.distractors(for: target, from: pool, seed: "seed")

        XCTAssertEqual(chosen.count, DistractorSelector.distractorCount)
        XCTAssertEqual(chosen.first?.label, similar.label)
        XCTAssertFalse(chosen.contains { $0.id == target.id })
    }

    func testCandidatesSharingAMeaningWithTheTargetAreExcluded() {
        let target = koreanCandidate("사과, 사죄")
        let synonym = koreanCandidate(" 사과(과일) ")
        let sharedSecondMeaning = koreanCandidate("사죄, 용서")
        let sameLabel = DistractorCandidate(id: UUID(), label: "사과,  사죄.", labelParts: ["포도"], meanings: ["포도"])
        let others = ["배, 열매", "감, 과일", "귤, 감귤"].map { koreanCandidate($0) }

        let chosen = selector.distractors(
            for: target,
            from: [synonym, sharedSecondMeaning, sameLabel] + others,
            seed: "seed"
        )

        XCTAssertEqual(Set(chosen.map(\.label)), Set(others.map(\.label)))
    }

    func testKoreanToEnglishExcludesHeadwordsWhoseMeaningAlsoAnswersThePrompt() {
        let target = DistractorCandidate(id: UUID(), label: "apple", labelParts: ["apple"], meanings: ["사과"])
        let apology = DistractorCandidate(id: UUID(), label: "apology", labelParts: ["apology"], meanings: ["사과", "사죄"])
        let others = ["table", "river", "window"].map {
            DistractorCandidate(id: UUID(), label: $0, labelParts: [$0], meanings: ["뜻-\($0)"])
        }

        let chosen = selector.distractors(for: target, from: [apology] + others, seed: "seed")

        XCTAssertEqual(Set(chosen.map(\.label)), ["table", "river", "window"])
    }

    func testDuplicateLabelsYieldOneOptionAndShortPoolsReturnFewer() {
        let target = koreanCandidate("포기하다")
        let duplicateA = koreanCandidate("거절하다")
        let duplicateB = koreanCandidate("거절하다 ")

        let chosen = selector.distractors(for: target, from: [duplicateA, duplicateB], seed: "seed")

        XCTAssertEqual(chosen.count, 1)
        XCTAssertEqual(chosen.first?.label.trimmingCharacters(in: .whitespaces), "거절하다")
    }

    func testSelectionIsDeterministicForSeedAndIndependentOfPoolOrder() {
        let target = koreanCandidate("사과")
        let pool = (0..<30).map { koreanCandidate("뜻\($0)") }

        let first = selector.distractors(for: target, from: pool, seed: "session-a")
        let reordered = selector.distractors(for: target, from: pool.reversed(), seed: "session-a")
        let varied = (0..<10).map {
            Set(selector.distractors(for: target, from: pool, seed: "session-\($0)").map(\.id))
        }

        XCTAssertEqual(first.map(\.id), reordered.map(\.id))
        XCTAssertEqual(first.count, DistractorSelector.distractorCount)
        XCTAssertGreaterThan(Set(varied).count, 1)
    }

    func testSimilarityWeightsFormAboveLengthAndMeaningCount() {
        let target = koreanCandidate("포기하다")
        let sameFormDifferentLength = koreanCandidate("아주 오랫동안 기다리다")
        let differentFormSameLength = koreanCandidate("자동차들")

        XCTAssertGreaterThan(
            DistractorSelector.similarity(of: sameFormDifferentLength, to: target),
            DistractorSelector.similarity(of: differentFormSameLength, to: target)
        )
    }

    private func koreanCandidate(_ label: String) -> DistractorCandidate {
        let parts = MeaningTextSplitter.split(label)
        return DistractorCandidate(id: UUID(), label: label, labelParts: parts, meanings: parts)
    }
}
