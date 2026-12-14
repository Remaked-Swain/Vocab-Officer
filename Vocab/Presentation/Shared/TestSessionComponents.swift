import SwiftUI

/// Final judgements committed during one test run, used only for the completion
/// summary. Grading and persistence stay in `LearningCoordinator`.
struct TestSessionTally: Equatable {
    /// Keyed by question index so retrying a failed completion never counts an
    /// answer twice.
    private var results: [Int: FinalResult] = [:]

    init() {}

    /// The final results of a reviewed test, in question order.
    init(answers: [PendingSessionAnswer]) {
        for (offset, answer) in answers.enumerated() {
            results[offset] = answer.finalResult
        }
    }

    var total: Int { results.count }

    func count(of result: FinalResult) -> Int {
        results.values.reduce(0) { $1 == result ? $0 + 1 : $0 }
    }

    /// Whole-percent share of correct answers; zero before any commit.
    var correctPercentage: Int {
        guard total > 0 else { return 0 }
        return Int((Double(count(of: .correct)) / Double(total) * 100).rounded())
    }

    mutating func record(_ result: FinalResult, forQuestionAt index: Int) {
        results[index] = result
    }
}

/// How long a judged answer stays on screen before the next question appears.
/// A correct answer only needs acknowledgement; a miss leaves time to read the
/// registered meanings. Pacing only: answers are corrected and saved in the
/// end-of-test review, never during the countdown.
enum TestAutoAdvancePolicy {
    static func delay(for result: FinalResult) -> Duration {
        switch result {
        case .correct: .milliseconds(800)
        case .incorrect, .unknown: .seconds(4)
        }
    }

    /// VoiceOver cannot finish reading the panel in time, so it keeps the
    /// manual confirmation instead of a countdown.
    static func countdown(for result: FinalResult, isVoiceOverEnabled: Bool) -> TestAutoAdvanceCountdown? {
        guard !isVoiceOverEnabled else { return nil }
        return TestAutoAdvanceCountdown(delay: delay(for: result))
    }
}

/// One automatic-advance run. A fresh `id` restarts the timer task and the bar;
/// clearing it (VoiceOver, an inactive scene) leaves only the manual advance.
struct TestAutoAdvanceCountdown: Equatable {
    let id = UUID()
    let delay: Duration

    var seconds: Double {
        let components = delay.components
        return Double(components.seconds) + Double(components.attoseconds) / 1e18
    }

    /// Static wording used instead of the animated bar when motion is reduced.
    var staticDescription: String {
        let wholeSeconds = Int(seconds.rounded())
        return wholeSeconds >= 2 ? "\(wholeSeconds)초 후 다음 문항" : "곧 다음 문항"
    }
}

/// Countdown indicator and the one advance action, identical on both platforms.
/// Reduce Motion or Low Power Mode swaps the animated bar for static text.
struct TestAutoAdvanceControls: View {
    let countdown: TestAutoAdvanceCountdown?
    let isLastQuestion: Bool
    let onAdvance: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @State private var progress = 0.0
    @State private var isLowPowerModeEnabled = ProcessInfo.processInfo.isLowPowerModeEnabled

    var body: some View {
        HStack(spacing: 12) {
            if let countdown {
                if reducesMotion || isLowPowerModeEnabled {
                    Text(countdown.staticDescription)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    Capsule()
                        .fill(.quaternary)
                        .frame(height: 6)
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(.tint)
                                .scaleEffect(x: progress, anchor: .leading)
                        }
                        .accessibilityHidden(true)
                        .onAppear {
                            withAnimation(.linear(duration: countdown.seconds)) {
                                progress = 1
                            }
                        }
                }
            }
            Spacer(minLength: 0)
            Button(isLastQuestion ? "답안 검토" : "다음", action: onAdvance)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
        }
        .task {
            for await _ in NotificationCenter.default.notifications(named: .NSProcessInfoPowerStateDidChange) {
                isLowPowerModeEnabled = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
        }
    }
}

/// End-of-test review: every answer of the run, misses first, editable before
/// the whole test is saved at once. Holds display and input only; validation
/// and persistence stay in `PendingSessionAnswer` and `LearningCoordinator`.
struct TestAnswerReviewView: View {
    @Binding var answers: [PendingSessionAnswer]
    /// Approved answers change the vocabulary, which only the Mac may author.
    let allowsAcceptedAlias: Bool
    let notice: String?
    let onFinish: () -> Void

    var body: some View {
        let missIndices = answers.indices.filter { answers[$0].judgement.automaticResult != .correct }
        let correctIndices = answers.indices.filter { answers[$0].judgement.automaticResult == .correct }
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("답안 검토")
                    .font(.title2.weight(.bold))
                Text("판정을 바로잡은 뒤 검토 완료를 누르면 이번 테스트가 한 번에 저장됩니다.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if !missIndices.isEmpty {
                section("오답·모름 \(missIndices.count)", indices: missIndices)
            }
            if !correctIndices.isEmpty {
                section("정답 \(correctIndices.count)", indices: correctIndices)
            }
            if let notice {
                Label(notice, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.red)
            }
            HStack {
                Text("보정 \(answers.filter(\.isCorrected).count)건")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                // No Return shortcut: the Return that opened the review must
                // never also finish it unseen.
                Button("검토 완료", action: onFinish)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
        }
    }

    private func section(_ title: String, indices: [Int]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
            ForEach(indices, id: \.self) { index in
                TestAnswerReviewRow(answer: $answers[index], allowsAcceptedAlias: allowsAcceptedAlias)
            }
        }
    }
}

private struct TestAnswerReviewRow: View {
    @Binding var answer: PendingSessionAnswer
    let allowsAcceptedAlias: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            AnswerComparisonView(question: answer.question, submittedAnswer: submittedAnswerText)
            Picker("최종 판정", selection: $answer.finalResult) {
                ForEach(FinalResult.judgementOrder, id: \.self) { judgement in
                    Text(judgement.title).tag(judgement)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 360)
            if answer.isCorrectedToCorrect {
                correctionDetails
            }
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: VocabMetrics.panelCornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: VocabMetrics.panelCornerRadius, style: .continuous)
                .stroke(answer.finalResult.tint.opacity(answer.isCorrected ? 0.7 : 0.3), lineWidth: answer.isCorrected ? 1.5 : 1)
        }
    }

    @ViewBuilder
    private var correctionDetails: some View {
        let question = answer.question
        if question.direction == .enToKo {
            Picker("확인한 핵심 뜻", selection: $answer.correctedMeaningID) {
                Text("선택하세요").tag(UUID?.none)
                ForEach(question.word.correctionCandidateMeanings) { meaning in
                    Text(meaning.text).tag(Optional(meaning.id))
                }
            }
            .frame(maxWidth: 420)
            if answer.isMissingCorrectedMeaning {
                Text("정답으로 보정하려면 확인한 핵심 뜻을 선택하세요.")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
        if question.format == .typed && allowsAcceptedAlias {
            Toggle("이 답안을 이후 허용 답안으로 추가", isOn: $answer.addsAcceptedAlias)
        } else {
            Text("이번 답안의 최종 판정에만 반영합니다.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var submittedAnswerText: String {
        let question = answer.question
        guard answer.judgement.automaticResult != .unknown || !answer.answer.isEmpty else { return "(모름)" }
        guard question.format == .multipleChoice else { return answer.answer.isEmpty ? "(입력 없음)" : answer.answer }
        return question.choices.first { $0.id.uuidString == answer.answer }?.label ?? "(선택 없음)"
    }
}

/// How a multiple-choice option is drawn before and after judgement.
enum ChoiceOptionAppearance: Equatable {
    case idle
    case selected
    case revealedCorrect
    case selectedIncorrect
    case dimmed

    static func resolve(option: MultipleChoiceOption, selectedAnswer: String, isJudged: Bool) -> ChoiceOptionAppearance {
        let isSelected = selectedAnswer == option.id.uuidString
        guard isJudged else { return isSelected ? .selected : .idle }
        if option.isCorrect { return .revealedCorrect }
        return isSelected ? .selectedIncorrect : .dimmed
    }

    var background: Color {
        switch self {
        case .idle, .dimmed: Color.secondary.opacity(0.10)
        case .selected: Color.accentColor.opacity(0.18)
        case .revealedCorrect: Color.green.opacity(0.18)
        case .selectedIncorrect: Color.red.opacity(0.16)
        }
    }

    var stroke: Color {
        switch self {
        case .idle, .dimmed: .clear
        case .selected: .accentColor.opacity(0.55)
        case .revealedCorrect: .green.opacity(0.60)
        case .selectedIncorrect: .red.opacity(0.55)
        }
    }

    var systemImage: String? {
        switch self {
        case .revealedCorrect: "checkmark.circle.fill"
        case .selectedIncorrect: "xmark.circle.fill"
        case .idle, .selected, .dimmed: nil
        }
    }
}

struct TestProgressHeader: View {
    let modeTitle: String
    let index: Int
    let total: Int
    var reducedQuestionCount: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(modeTitle)
                    .font(.headline)
                if let reducedQuestionCount {
                    StatusBadge(title: "축소 세션 \(reducedQuestionCount)문항", systemImage: "info.circle", tint: .orange)
                }
                Spacer()
                Text("\(index + 1) / \(total)")
                    .font(.callout.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("\(total)문항 중 \(index + 1)번째")
            }
            ProgressView(value: Double(index), total: Double(max(total, 1)))
                .accessibilityHidden(true)
        }
    }
}

struct TestPromptCard: View {
    let question: SessionQuestion

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                StatusBadge(title: question.direction.shortTitle, systemImage: "arrow.left.arrow.right", tint: .secondary)
                StatusBadge(title: question.format.title, tint: .secondary)
                Spacer(minLength: 0)
            }
            Text(question.prompt)
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.6)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, minHeight: 88)
        }
        .padding(16)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: VocabMetrics.cardCornerRadius, style: .continuous))
    }
}

struct ChoiceOptionButton: View {
    let number: Int
    let label: String
    let appearance: ChoiceOptionAppearance
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                Text("\(number)")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 22)
                Text(label)
                    .font(.headline)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let systemImage = appearance.systemImage {
                    Image(systemName: systemImage)
                        .foregroundStyle(appearance == .revealedCorrect ? Color.green : Color.red)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .padding(14)
            .background(appearance.background, in: RoundedRectangle(cornerRadius: VocabMetrics.panelCornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: VocabMetrics.panelCornerRadius, style: .continuous)
                    .stroke(appearance.stroke, lineWidth: 1.5)
            }
            .opacity(appearance == .dimmed ? 0.6 : 1)
            .contentShape(RoundedRectangle(cornerRadius: VocabMetrics.panelCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(number)번, \(label)")
    }
}

/// The automatic judgement headline at the top of the acknowledgement panel.
struct JudgementBanner: View {
    let result: JudgeResult

    var body: some View {
        let automatic = result.automaticResult
        HStack(spacing: 10) {
            Image(systemName: automatic.systemImage)
                .font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text("자동 판정: \(automatic.title)")
                    .font(.headline)
                if result.isTypoSuggestion {
                    Text("근접 오타일 수 있습니다. 자동 정답 처리하지 않으니 필요하면 직접 보정하세요.")
                        .font(.callout)
                } else if automatic == .incorrect {
                    Text("원문과 등록 의미를 확인한 뒤 확정하거나 정답으로 보정하세요.")
                        .font(.callout)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(automatic.tint)
        .accessibilityElement(children: .combine)
    }
}

/// Headword, every meaning and the submitted answer, shown before confirmation.
struct AnswerComparisonView: View {
    let question: SessionQuestion
    let submittedAnswer: String

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 8) {
            row("원문", question.word.term, emphasized: true)
            row("등록 의미", question.word.meaningsDisplayText, emphasized: false)
            row("입력 답안", submittedAnswer, emphasized: false)
            if question.format == .multipleChoice,
               let correct = question.choices.first(where: \.isCorrect) {
                row("정답", correct.label, emphasized: true)
            }
        }
        .textSelection(.enabled)
    }

    private func row(_ title: String, _ value: String, emphasized: Bool) -> some View {
        GridRow {
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.leading)
            Text(value)
                .font(emphasized ? .body.weight(.semibold) : .body)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct TestCompletionView: View {
    let modeTitle: String
    let tally: TestSessionTally
    /// Includes the test just finished; nil hides the card when the count is unavailable.
    let completedTodayCount: Int?
    let onClose: () -> Void

    var body: some View {
        // Scrolls only when a small screen or large text cannot fit the summary.
        ViewThatFits(in: .vertical) {
            summary
            ScrollView { summary }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var summary: some View {
        VStack(spacing: 24) {
            VStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(.tint)
                Text("테스트 완료")
                    .font(.title.weight(.bold))
                Text("\(modeTitle) · \(tally.total)문항 · 정답률 \(tally.correctPercentage)%")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    ForEach(FinalResult.judgementOrder, id: \.self) { result in
                        VStack(spacing: 6) {
                            Image(systemName: result.systemImage)
                                .foregroundStyle(result.tint)
                            Text("\(tally.count(of: result))")
                                .font(.title2.monospacedDigit().weight(.semibold))
                            Text(result.title)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(.background.secondary, in: RoundedRectangle(cornerRadius: VocabMetrics.panelCornerRadius, style: .continuous))
                        .accessibilityElement(children: .combine)
                    }
                }
                if let completedTodayCount {
                    completedTodayCard(count: completedTodayCount)
                }
            }
            .frame(maxWidth: 420)
            Text("결과는 학습 기록과 복습 상태에 이미 반영되었습니다.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button(action: onClose) {
                Text("닫기")
                    .frame(minWidth: 120)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }

    private func completedTodayCard(count: Int) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "calendar")
                .foregroundStyle(.tint)
            Text("오늘 수행한 테스트")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text("\(count)회")
                .font(.title2.monospacedDigit().weight(.semibold))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: VocabMetrics.panelCornerRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
