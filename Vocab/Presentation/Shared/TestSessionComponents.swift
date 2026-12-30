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
    /// macOS has no navigation title here, so the heading scrolls with the list
    /// (never a header in a VStack above the scroll container).
    var showsTitle = false
    /// The page inset, shared by the list and the pinned finish bar.
    var contentPadding: CGFloat = 16
    let onFinish: () -> Void

    var body: some View {
        let missIndices = answers.indices.filter { answers[$0].judgement.automaticResult != .correct }
        let correctIndices = answers.indices.filter { answers[$0].judgement.automaticResult == .correct }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if showsTitle {
                    Text("답안 검토")
                        .font(.title2.weight(.bold))
                }
                Text("판정을 바로잡은 뒤 검토 완료를 누르면 이번 테스트가 한 번에 저장됩니다.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if !missIndices.isEmpty {
                    section("오답·모름 \(missIndices.count)", indices: missIndices)
                }
                if !correctIndices.isEmpty {
                    section("정답 \(correctIndices.count)", indices: correctIndices)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(contentPadding)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            TestActionBar(horizontalPadding: contentPadding) {
                if let notice {
                    Label(notice, systemImage: "exclamationmark.circle")
                        .font(.callout)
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

/// The final judgement control of one reviewed answer.
///
/// iOS draws its own segments: a system segmented control claims a touch that
/// rests on it, so the review list could not be dragged from there. Segments
/// react to a tap gesture rather than a `Button`, which would also fire when a
/// drag ends on it and silently change the judgement (#71).
private struct FinalJudgementSelector: View {
    @Binding var selection: FinalResult

    var body: some View {
        #if os(iOS)
        HStack(spacing: 0) {
            ForEach(FinalResult.judgementOrder, id: \.self) { judgement in
                segment(judgement)
            }
        }
        .padding(2)
        .background(.quaternary, in: Capsule())
        #else
        Picker("최종 판정", selection: $selection) {
            ForEach(FinalResult.judgementOrder, id: \.self) { judgement in
                Text(judgement.title).tag(judgement)
            }
        }
        .pickerStyle(.segmented)
        #endif
    }

    #if os(iOS)
    private func segment(_ judgement: FinalResult) -> some View {
        let isSelected = selection == judgement
        return Text(judgement.title)
            .font(.subheadline.weight(isSelected ? .semibold : .regular))
            .frame(maxWidth: .infinity, minHeight: 40)
            .background {
                if isSelected {
                    Capsule().fill(judgement.tint.opacity(0.25))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { selection = judgement }
            .accessibilityLabel("최종 판정, \(judgement.title)")
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
    #endif
}

private struct TestAnswerReviewRow: View {
    @Binding var answer: PendingSessionAnswer
    let allowsAcceptedAlias: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            AnswerComparisonView(question: answer.question, submittedAnswer: submittedAnswerText)
            FinalJudgementSelector(selection: $answer.finalResult)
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
        VStack(spacing: 6) {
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
                .frame(maxWidth: .infinity, minHeight: 56)
        }
        .padding(12)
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
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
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

/// Bottom bar pinned in the runner's safe-area inset (never a second scroll
/// container), so answer actions, the judgement and the advance control stay
/// visible however tall the question is. Before judgement it holds 모름/제출;
/// afterwards the feedback and countdown replace them in the same place.
struct TestActionBar<Content: View>: View {
    /// Matches the page's content inset so the bar lines up with the question.
    var horizontalPadding: CGFloat = 16
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        .overlay(alignment: .top) {
            Divider()
        }
    }
}

/// 모름 and, for typed questions, 제출 — the same order and width on both platforms.
struct TestAnswerActions: View {
    let showsSubmit: Bool
    let onUnknown: () -> Void
    let onSubmit: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onUnknown) {
                Text("모름").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            if showsSubmit {
                Button(action: onSubmit) {
                    Text("제출").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .controlSize(.large)
    }
}

/// Compact judgement shown in the action bar: the result, the answer the
/// question asked for (headword for Korean→English, every registered meaning
/// for both directions) and the submitted text when it was not accepted.
struct TestFeedbackSummary: View {
    let result: JudgeResult
    let question: SessionQuestion
    /// Typed text, or nil when there is nothing worth repeating (multiple
    /// choice already marks the options, an empty answer, a correct one).
    let rejectedAnswer: String?

    init(result: JudgeResult, question: SessionQuestion, submittedAnswer: String) {
        self.result = result
        self.question = question
        let isWorthRepeating = question.format == .typed
            && result.automaticResult != .correct
            && !submittedAnswer.isEmpty
        rejectedAnswer = isWorthRepeating ? submittedAnswer : nil
    }

    var body: some View {
        let automatic = result.automaticResult
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label(automatic.title, systemImage: automatic.systemImage)
                    .font(.headline)
                    .foregroundStyle(automatic.tint)
                if result.isTypoSuggestion {
                    Text("근접 오타일 수 있어요")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if automatic != .correct {
                    Text("답안 검토에서 바로잡기")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 4) {
                if question.direction == .koToEn {
                    row("원문", question.word.term, emphasized: true)
                }
                row("뜻", question.word.meaningsDisplayText, emphasized: question.direction == .enToKo)
                if let rejectedAnswer {
                    row("입력", rejectedAnswer, emphasized: false)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func row(_ title: String, _ value: String, emphasized: Bool) -> some View {
        GridRow {
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
            Text(value)
                .font(emphasized ? .callout.weight(.semibold) : .callout)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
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
    /// When the finished test was saved; its Seoul day is the one summarized.
    let completedAt: Date
    let onClose: () -> Void
    @Environment(\.modelContext) private var context
    @State private var dailyProgress: [DailyTestProgress]?
    @State private var hasProgressFailed = false

    var body: some View {
        // Scrolls only when a small screen or large text cannot fit the summary.
        ViewThatFits(in: .vertical) {
            summary
            ScrollView { summary }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Loads off the main actor, so the summary never waits for the counts.
        .task(id: completedAt) {
            do {
                dailyProgress = try await VocabLibraryReadModel.dailyTestProgress(
                    asOf: completedAt,
                    in: context.container
                )
            } catch {
                hasProgressFailed = true
            }
        }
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
                // Display only: a failed count hides the card, never the completion.
                if let dailyProgress {
                    DailyTestProgressCard(progress: dailyProgress)
                } else if !hasProgressFailed {
                    DailyTestProgressCard(progress: DailyTestProgress.placeholder)
                        .redacted(reason: .placeholder)
                        .accessibilityHidden(true)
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
}

private extension DailyTestProgress {
    /// Holds the layout while the first load runs.
    static let placeholder = TestMode.allCases.map {
        DailyTestProgress(mode: $0, completedCount: 0, target: DailyTestTarget(minimum: 1, recommended: 1))
    }
}

/// Today's tests per mode against the daily minimum and recommended counts.
private struct DailyTestProgressCard: View {
    let progress: [DailyTestProgress]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "calendar")
                    .foregroundStyle(.tint)
                Text("오늘 수행한 테스트")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(progress, id: \.mode) { DailyTestProgressRow(progress: $0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: VocabMetrics.panelCornerRadius, style: .continuous))
    }
}

private struct DailyTestProgressRow: View {
    let progress: DailyTestProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            // Large text moves the status to its own line instead of cutting it.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    title
                    status
                    Spacer(minLength: 8)
                    count
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        title
                        Spacer(minLength: 8)
                        count
                    }
                    status
                }
            }
            if progress.level != .untargeted {
                DailyTestProgressBar(progress: progress)
                Text(progress.target.title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var title: some View {
        Text(progress.mode.shortTitle)
            .font(.callout.weight(.semibold))
    }

    private var status: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: progress.level.systemImage)
            Text(progress.statusTitle)
        }
        .font(.caption)
        .foregroundStyle(progress.level.tint)
    }

    private var count: some View {
        Text("\(progress.completedCount)회")
            .font(.title3.monospacedDigit().weight(.semibold))
    }
}

/// Today's tests per mode on the test tab, so checking them takes no test.
/// One line per mode keeps the start button on screen on small iPhones.
/// A single view, to sit in one list row and own one loading task.
struct DailyTestProgressSummary: View {
    @Environment(\.modelContext) private var context
    @Environment(\.vocabStoreRevision) private var storeRevision
    @State private var progress: [DailyTestProgress]?
    @State private var hasLoadFailed = false

    var body: some View {
        Group {
            if hasLoadFailed {
                Text("오늘 횟수를 불러오지 못했습니다.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if let progress {
                DailyTestProgressLines(progress: progress)
            } else {
                DailyTestProgressLines(progress: DailyTestProgress.placeholder)
                    .redacted(reason: .placeholder)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        .task(id: storeRevision) {
            guard await PageReloadPolicy.shouldLoad(hasSnapshot: progress != nil) else { return }
            await reloadEverySeoulDay()
        }
    }

    /// Loads now and again at each Seoul midnight, when the counts reset
    /// without any store change.
    private func reloadEverySeoulDay() async {
        let calendar = StudyCalendar()
        while !Task.isCancelled {
            let now = Date.now
            await load(asOf: now)
            guard let nextDayStart = calendar.date(byAddingDays: 1, to: calendar.startOfDay(for: now)) else { return }
            // Sleep only throws on cancellation, which ends the loop.
            try? await Task.sleep(for: .seconds(max(1, nextDayStart.timeIntervalSinceNow)))
        }
    }

    private func load(asOf date: Date) async {
        do {
            let loaded = try await VocabLibraryReadModel.dailyTestProgress(asOf: date, in: context.container)
            guard !Task.isCancelled else { return }
            progress = loaded
            hasLoadFailed = false
        } catch {
            guard !Task.isCancelled else { return }
            hasLoadFailed = true
        }
    }
}

struct DailyTestProgressLines: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let progress: [DailyTestProgress]

    var body: some View {
        // Larger text leaves the one-line bar too short to read its marks.
        if dynamicTypeSize >= .xxLarge {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(progress, id: \.mode) { DailyTestProgressRow(progress: $0) }
            }
        } else {
            lines
                .accessibilityRepresentation {
                    VStack {
                        ForEach(progress, id: \.mode) { item in
                            Text(item.accessibilityDescription)
                        }
                    }
                }
        }
    }

    private var lines: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(progress, id: \.mode) { item in
                GridRow {
                    // Not a Label: inside an iOS List row it drops the title here
                    // and grows to the row's icon size.
                    HStack(spacing: 4) {
                        Image(systemName: item.level.systemImage)
                            .foregroundStyle(item.level.tint)
                        Text(item.mode.shortTitle)
                    }
                    .font(.callout.weight(.semibold))
                    .fixedSize()
                    if item.level == .untargeted {
                        Text(item.statusTitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        DailyTestProgressBar(progress: item)
                    }
                    Text("\(item.completedCount)회")
                        .font(.callout.monospacedDigit().weight(.semibold))
                        .fixedSize()
                        .gridColumnAlignment(.trailing)
                    Text(item.level == .untargeted ? "" : item.target.title)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
        }
    }
}

/// Fills toward the recommended count, with a mark at the minimum. Tests past
/// the recommended count keep the bar full; the number beside it shows them.
private struct DailyTestProgressBar: View {
    let progress: DailyTestProgress

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.quaternary)
                    .frame(height: 8)
                Capsule()
                    .fill(progress.level.tint)
                    .frame(width: geometry.size.width * fraction(of: progress.completedCount), height: 8)
                mark(at: progress.target.minimum, in: geometry.size.width)
                mark(at: progress.target.recommended, in: geometry.size.width)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }

    private func mark(at count: Int, in width: CGFloat) -> some View {
        let markWidth: CGFloat = 2
        return Rectangle()
            .fill(.primary)
            .frame(width: markWidth)
            .offset(x: (width - markWidth) * fraction(of: count))
    }

    private func fraction(of count: Int) -> CGFloat {
        guard progress.target.recommended > 0 else { return 0 }
        return min(1, CGFloat(count) / CGFloat(progress.target.recommended))
    }
}

#Preview("오늘 수행한 테스트") {
    DailyTestProgressCard(progress: [
        DailyTestProgress(mode: .today, completedCount: 5, target: DailyTestTarget(minimum: 5, recommended: 5)),
        DailyTestProgress(mode: .review, completedCount: 7, target: DailyTestTarget(minimum: 7, recommended: 8)),
        DailyTestProgress(mode: .mixed, completedCount: 0, target: DailyTestTarget(minimum: 1, recommended: 1))
    ])
    .padding()
}
