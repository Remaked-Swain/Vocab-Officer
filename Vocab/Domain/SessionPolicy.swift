import Foundation

public struct MixedSessionCompositionPolicy: Sendable {
    public let questionLimit: Int
    public let promotionDueQuota: Int
    public let activeReviewQuota: Int
    public let masteryMaintenanceQuota: Int
    public let broadRotationTarget: Int

    public init(
        questionLimit: Int = 20,
        promotionDueQuota: Int = 6,
        activeReviewQuota: Int = 4,
        masteryMaintenanceQuota: Int = 2,
        broadRotationTarget: Int = 8
    ) {
        precondition(questionLimit > 0)
        precondition(promotionDueQuota >= 0)
        precondition(activeReviewQuota >= 0)
        precondition(masteryMaintenanceQuota >= 0)
        precondition(broadRotationTarget >= 0)
        precondition(
            promotionDueQuota + activeReviewQuota + masteryMaintenanceQuota + broadRotationTarget
                <= questionLimit
        )
        self.questionLimit = questionLimit
        self.promotionDueQuota = promotionDueQuota
        self.activeReviewQuota = activeReviewQuota
        self.masteryMaintenanceQuota = masteryMaintenanceQuota
        self.broadRotationTarget = broadRotationTarget
    }

    public func select<ID: Hashable & Sendable>(
        promotionDue: [ID],
        promotionDueCategoryIDs: Set<ID>,
        activeReview: [ID],
        activeReviewCategoryIDs: Set<ID>,
        masteryMaintenance: [ID],
        broadRotation: [ID],
        presentedToday: Set<ID>
    ) -> [ID] {
        let maintenanceIDs = Set(masteryMaintenance)
        let excludedFromBroad = promotionDueCategoryIDs
            .union(activeReviewCategoryIDs)
            .union(maintenanceIDs)
        let broad = broadRotation.filter { !excludedFromBroad.contains($0) }
        var selected: [ID] = []
        var selectedIDs = Set<ID>()
        var promotionCount = 0
        var reviewCount = 0
        var maintenanceCount = 0

        func append(_ candidates: [ID]) {
            for candidate in candidates where selected.count < questionLimit {
                guard !selectedIDs.contains(candidate) else { continue }
                let isPromotionDue = promotionDueCategoryIDs.contains(candidate)
                let isReview = activeReviewCategoryIDs.contains(candidate)
                let isMaintenance = maintenanceIDs.contains(candidate)
                guard !isPromotionDue || promotionCount < promotionDueQuota else { continue }
                guard !isReview || reviewCount < activeReviewQuota else { continue }
                guard !isMaintenance || maintenanceCount < masteryMaintenanceQuota else { continue }
                selectedIDs.insert(candidate)
                selected.append(candidate)
                if isPromotionDue { promotionCount += 1 }
                if isReview { reviewCount += 1 }
                if isMaintenance { maintenanceCount += 1 }
            }
        }

        append(masteryMaintenance.filter { !presentedToday.contains($0) })
        append(promotionDue.filter { !presentedToday.contains($0) })
        append(activeReview.filter { !presentedToday.contains($0) })
        append(broad.filter { !presentedToday.contains($0) })

        guard selected.count < questionLimit else { return selected }
        append(masteryMaintenance.filter(presentedToday.contains))
        append(promotionDue.filter(presentedToday.contains))
        append(activeReview.filter(presentedToday.contains))
        append(broad.filter(presentedToday.contains))
        return selected
    }
}

/// Orders Review-mode active-review candidates so repeated same-day Review
/// sessions rotate (#64): words not yet presented today come before words
/// already presented today, and within each group the highest-priority tier
/// takes at most its capped share of the slots while lower tiers fill the
/// rest stalest-first. A group short of either tier backfills from the other.
public struct ReviewSessionSelectionPolicy: Sendable {
    public struct Candidate<ID: Hashable & Sendable>: Sendable {
        public let id: ID
        public let priority: Int
        public let lastPresentedAt: Date?
        public let presentationCount: Int
        public let wasPresentedToday: Bool

        public init(
            id: ID,
            priority: Int,
            lastPresentedAt: Date?,
            presentationCount: Int,
            wasPresentedToday: Bool
        ) {
            self.id = id
            self.priority = priority
            self.lastPresentedAt = lastPresentedAt
            self.presentationCount = presentationCount
            self.wasPresentedToday = wasPresentedToday
        }
    }

    public let regularSlots: Int
    public let topTierQuota: Int

    public init(regularSlots: Int = 14, topTierQuota: Int = 8) {
        precondition(regularSlots > 0)
        precondition(topTierQuota > 0 && topTierQuota <= regularSlots)
        self.regularSlots = regularSlots
        self.topTierQuota = topTierQuota
    }

    /// Top-tier cap for `slots`, scaled from `topTierQuota / regularSlots`
    /// and rounded up so a shrunken session keeps at least one urgent word.
    public func topTierCap(forSlots slots: Int) -> Int {
        guard slots > 0 else { return 0 }
        return (slots * topTierQuota + regularSlots - 1) / regularSlots
    }

    /// Returns every candidate ID once. Its first `slots` entries honor the
    /// top-tier cap whenever lower tiers have enough candidates; the rest is
    /// the leftover order. `candidates` must already be in priority order,
    /// which breaks ties. O(n log n).
    public func order<ID: Hashable & Sendable>(
        _ candidates: [Candidate<ID>],
        slots: Int
    ) -> [ID] {
        guard let topPriority = candidates.map(\.priority).max() else { return [] }
        var remainingTopCap = topTierCap(forSlots: slots)
        var ordered: [ID] = []
        ordered.reserveCapacity(candidates.count)

        // Unseen-today first: a group larger than the open slots fills them,
        // so the seen-today group only gets slots when unseen words run out.
        for wasPresentedToday in [false, true] {
            let group = candidates.filter { $0.wasPresentedToday == wasPresentedToday }
            let top = group.filter { $0.priority == topPriority }.map(\.id)
            let lower = stalestFirst(group.filter { $0.priority < topPriority })
            let openSlots = max(slots - ordered.count, 0)
            let topTake = min(top.count, remainingTopCap, openSlots)
            let lowerTake = min(lower.count, openSlots - topTake)
            let topBackfill = min(top.count - topTake, openSlots - topTake - lowerTake)
            let topLead = topTake + topBackfill
            ordered += top.prefix(topLead)
            ordered += lower.prefix(lowerTake)
            ordered += top.dropFirst(topLead)
            ordered += lower.dropFirst(lowerTake)
            remainingTopCap -= topTake
        }
        return ordered
    }

    /// Never-presented first, then oldest presentation, then fewer
    /// presentations; the incoming priority order breaks the remaining ties.
    private func stalestFirst<ID>(_ candidates: [Candidate<ID>]) -> [ID] {
        candidates.enumerated().sorted { lhs, rhs in
            let left = lhs.element
            let right = rhs.element
            if left.lastPresentedAt != right.lastPresentedAt {
                return (left.lastPresentedAt ?? .distantPast) < (right.lastPresentedAt ?? .distantPast)
            }
            if left.presentationCount != right.presentationCount {
                return left.presentationCount < right.presentationCount
            }
            return lhs.offset < rhs.offset
        }.map(\.element.id)
    }
}
