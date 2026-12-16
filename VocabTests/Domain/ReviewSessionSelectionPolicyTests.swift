import Foundation
import XCTest
@testable import Vocab

final class ReviewSessionSelectionPolicyTests: XCTestCase {
    private typealias Candidate = ReviewSessionSelectionPolicy.Candidate<String>
    private let policy = ReviewSessionSelectionPolicy()
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testTopTierCapIsEightOfFourteenAndScalesWithSlots() {
        XCTAssertEqual(policy.topTierCap(forSlots: 14), 8)
        XCTAssertEqual(policy.topTierCap(forSlots: 10), 6)
        XCTAssertEqual(policy.topTierCap(forSlots: 1), 1)
        XCTAssertEqual(policy.topTierCap(forSlots: 0), 0)
    }

    func testManyTopTierWordsLeaveSlotsForLowerTiers() {
        let top = (0..<20).map { candidate("top\($0)", priority: 3) }
        let lower = (0..<10).map { candidate("low\($0)", priority: 1) }

        let selected = Array(policy.order(top + lower, slots: 14).prefix(14))

        XCTAssertEqual(selected.filter { $0.hasPrefix("top") }, (0..<8).map { "top\($0)" })
        XCTAssertEqual(selected.filter { $0.hasPrefix("low") }.count, 6)
    }

    func testLowerTiersFillStalestFirstRegardlessOfPriority() {
        let top = (0..<10).map { candidate("top\($0)", priority: 3) }
        let recentHigh = candidate("recent", priority: 2, lastPresented: -3_600)
        let staleLow = candidate("stale", priority: 1, lastPresented: -864_000)
        let neverShown = candidate("never", priority: 1, lastPresented: nil)

        let order = policy.order(top + [recentHigh, staleLow, neverShown], slots: 10)

        XCTAssertEqual(Array(order.prefix(10)).filter { !$0.hasPrefix("top") }, ["never", "stale", "recent"])
    }

    func testShortLowerTiersBackfillFromTopTier() {
        let top = (0..<20).map { candidate("top\($0)", priority: 3) }
        let lower = [candidate("low", priority: 1)]

        let order = policy.order(top + lower, slots: 14)

        XCTAssertEqual(order.count, 21)
        XCTAssertEqual(Set(order.prefix(14)), Set((0..<13).map { "top\($0)" } + ["low"]))
    }

    func testShortTopTierBackfillsFromLowerTiers() {
        let top = [candidate("top", priority: 3)]
        let lower = (0..<20).map { candidate("low\($0)", priority: 1, lastPresented: Double(-$0)) }

        let selected = policy.order(top + lower, slots: 14).prefix(14)

        XCTAssertEqual(selected.count, 14)
        XCTAssertTrue(selected.contains("top"))
    }

    func testWordsPresentedTodayWaitWhileUnseenCandidatesRemain() {
        let seenTop = (0..<5).map { candidate("seen\($0)", priority: 3, presentedToday: true) }
        let unseenLower = (0..<14).map { candidate("unseen\($0)", priority: 1) }

        let selected = policy.order(seenTop + unseenLower, slots: 14).prefix(14)

        XCTAssertTrue(selected.allSatisfy { $0.hasPrefix("unseen") })
    }

    func testSeenTodayWordsFillAfterUnseenRunOutUnderTheSharedCap() {
        let unseenTop = (0..<3).map { candidate("unseenTop\($0)", priority: 3) }
        let seenTop = (0..<10).map { candidate("seenTop\($0)", priority: 3, presentedToday: true) }
        let seenLower = (0..<10).map { candidate("seenLow\($0)", priority: 1, presentedToday: true) }

        let order = policy.order(unseenTop + seenTop + seenLower, slots: 14)
        let selected = Array(order.prefix(14))

        XCTAssertEqual(Array(selected.prefix(3)), (0..<3).map { "unseenTop\($0)" })
        XCTAssertEqual(selected.filter { $0.hasPrefix("seenTop") }.count, 5)
        XCTAssertEqual(selected.filter { $0.hasPrefix("seenLow") }.count, 6)
        XCTAssertEqual(Set(order).count, order.count)
        XCTAssertEqual(order.count, 23)
    }

    func testEmptyCandidatesProduceNoOrder() {
        XCTAssertEqual(policy.order([Candidate](), slots: 14), [])
    }

    private func candidate(
        _ id: String,
        priority: Int,
        lastPresented offset: TimeInterval? = -86_400,
        presentedToday: Bool = false
    ) -> Candidate {
        Candidate(
            id: id,
            priority: priority,
            lastPresentedAt: offset.map { now.addingTimeInterval($0) },
            presentationCount: 1,
            wasPresentedToday: presentedToday
        )
    }
}
