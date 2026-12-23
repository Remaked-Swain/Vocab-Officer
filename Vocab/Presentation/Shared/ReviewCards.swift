import SwiftUI

/// Which review cards show their meanings. Display only: revealing a meaning
/// never records progress. Cards that arrive later follow the last "all" choice.
struct MeaningRevealState: Equatable {
    private(set) var showsAll = false
    /// Cards turned the other way since the last "all" choice.
    private var exceptions: Set<UUID> = []

    func isRevealed(_ id: UUID) -> Bool {
        showsAll != exceptions.contains(id)
    }

    mutating func toggle(_ id: UUID) {
        if exceptions.remove(id) == nil {
            exceptions.insert(id)
        }
    }

    mutating func setAll(revealed: Bool) {
        showsAll = revealed
        exceptions.removeAll()
    }
}

extension ReviewPriorityGroup.Tier {
    var title: String {
        switch self {
        case .high: "우선순위 높음"
        case .medium: "우선순위 보통"
        case .low: "우선순위 낮음"
        }
    }
}

extension WordSummary {
    /// Why the word is on the review list, such as "2일 전 틀림 · 실패 2회";
    /// `nil` when neither fact is known.
    func reviewReasonText(now: Date) -> String? {
        var parts: [String] = []
        if let lastWrongAt {
            // A clock behind the device that answered must not show a negative day.
            switch max(SeoulCalendar.dayCount(from: lastWrongAt, to: now), 0) {
            case 0: parts.append("오늘 틀림")
            case 1: parts.append("어제 틀림")
            case let days: parts.append("\(days)일 전 틀림")
            }
        }
        if failureCheck > 0 {
            parts.append("실패 \(failureCheck)회")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// The review list on both platforms: the control for every meaning and one
/// card section per priority tier.
struct ReviewCardGrid<Accessory: View>: View {
    let groups: [ReviewPriorityGroup]
    /// An extra status line per card.
    var footnote: (WordSummary) -> String? = { _ in nil }
    /// Actions that explain the meaning, so they appear only once it is shown.
    @ViewBuilder var accessory: (WordSummary) -> Accessory

    @State private var reveal = MeaningRevealState()

    var body: some View {
        let now = Date.now
        VStack(spacing: 8) {
            revealControl
            LazyVGrid(columns: VocabMetrics.cardGridColumns, spacing: VocabMetrics.cardGridSpacing) {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.words) { word in
                            ReviewWordCard(
                                word: word,
                                reason: word.reviewReasonText(now: now),
                                footnote: footnote(word),
                                isRevealed: reveal.isRevealed(word.id),
                                onToggle: { reveal.toggle(word.id) },
                                accessory: { accessory(word) }
                            )
                        }
                    } header: {
                        tierHeader(group)
                    }
                }
            }
        }
    }

    private func tierHeader(_ group: ReviewPriorityGroup) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(group.tier.title)
                .font(.headline)
            Text("\(group.words.count)단어")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var revealControl: some View {
        HStack {
            Text("뜻을 먼저 떠올린 뒤 카드를 눌러 확인하세요.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Button(reveal.showsAll ? "뜻 모두 가리기" : "뜻 모두 보기") {
                reveal.setAll(revealed: !reveal.showsAll)
            }
            .buttonStyle(.bordered)
        }
    }
}

/// A review card that keeps its meanings hidden until the learner has tried to
/// recall them. Meanings are never truncated, and every card in a grid row
/// fills the row's height (learning policy).
struct ReviewWordCard<Accessory: View>: View {
    let word: WordSummary
    let reason: String?
    let footnote: String?
    let isRevealed: Bool
    let onToggle: () -> Void
    @ViewBuilder var accessory: () -> Accessory

    /// Keeps the bottom line clear for the accessory, so revealing a one-line
    /// meaning does not change the card's height.
    private static var accessorySize: CGFloat { 36 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: VocabMetrics.cardCornerRadius, style: .continuous)
        Button(action: onToggle) {
            VStack(alignment: .leading, spacing: 10) {
                Text(word.term)
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(isRevealed ? word.meaningsText : "눌러서 뜻 보기")
                    .font(.body)
                    .foregroundStyle(isRevealed ? .primary : .tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 2) {
                    if let reason {
                        Text(reason)
                    }
                    if let footnote {
                        Text(footnote)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(minHeight: Self.accessorySize, alignment: .bottomLeading)
                .padding(.trailing, Self.accessorySize)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(16)
            .background(
                isRevealed ? AnyShapeStyle(Color.accentColor.opacity(0.10)) : AnyShapeStyle(.background.secondary),
                in: shape
            )
            .overlay {
                shape.stroke(isRevealed ? Color.accentColor.opacity(0.35) : Color.secondary.opacity(0.20), lineWidth: 1)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(word.term)
        .accessibilityValue(
            [isRevealed ? word.meaningsText : "뜻 가려짐", reason, footnote]
                .compactMap(\.self)
                .joined(separator: ", ")
        )
        .accessibilityHint(isRevealed ? "눌러서 뜻을 가립니다" : "눌러서 뜻을 봅니다")
        // Beside the button, not inside it, so it stays a separate control.
        .overlay(alignment: .bottomTrailing) {
            if isRevealed {
                accessory()
                    .padding(12)
            }
        }
    }
}
