import SwiftData
import SwiftUI
#if os(macOS)
import AppKit
#endif

struct TestSetupView: View {
    @Environment(\.modelContext) private var context
    @State private var mode: SessionMode = .mixed
    @State private var direction: PracticeDirection = .enToKo
    @State private var format: QuestionFormat = .typed
    @State private var activeRun: TestRun?
    @State private var isStarting = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("한 회차는 최대 20개의 고유 단어로 구성됩니다.")
                .font(.callout)
                .foregroundStyle(.secondary)

            Form {
                Section {
                    Picker("모드", selection: $mode) {
                        ForEach(SessionMode.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text(mode.setupDescription)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Section {
                    Picker("방향", selection: $direction) {
                        ForEach(PracticeDirection.allCases, id: \.self) { direction in
                            Text(direction.shortTitle).tag(direction)
                        }
                    }
                    .pickerStyle(.segmented)
                    Picker("시험 방식", selection: $format) {
                        ForEach(QuestionFormat.allCases) { format in
                            Text(format.title).tag(format)
                        }
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text(format.setupDescription)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .controlSize(.large)
            .frame(maxWidth: 620)

            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
            }
            HStack(spacing: 12) {
                // Prominent Mac buttons stay text-only: a symbol inside them can take
                // the accent fill color and vanish while the button is enabled.
                Button(format.startButtonTitle, action: start)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("⌘Return")
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(isStarting || activeRun != nil)
                if isStarting {
                    ProgressView()
                        .controlSize(.small)
                    Text("테스트 준비 중...")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()
        }
        .padding(32)
        #if os(macOS)
        .background(TestRunnerWindowPresenter(run: $activeRun, context: context))
        #else
        .sheet(item: $activeRun) { run in
            TestRunnerView(run: run, onClose: { activeRun = nil })
                .frame(minWidth: 720, minHeight: 560)
        }
        #endif
    }

    private func start() {
        guard !isStarting, activeRun == nil else { return }
        isStarting = true
        error = nil

        let mode = mode
        let direction = direction
        let format = format
        Task { @MainActor in
            await Task.yield()
            do {
                let result = try LearningCoordinator(context: context).generateSession(mode: mode, direction: direction, format: format)
                activeRun = TestRun(session: result.0, questions: result.1)
            } catch let caughtError {
                activeRun = nil
                self.error = caughtError.localizedDescription
            }
            isStarting = false
        }
    }

}

struct TestRun: Identifiable {
    let session: TestSessionRecord
    let questions: [SessionQuestion]
    var id: UUID { session.id }
}

/// Answers judged in a runner but not yet saved. The window reads it to warn
/// before closing, because a test is saved only when its review finishes.
@MainActor
final class TestRunCloseGuard {
    var unsavedAnswerCount = 0
}

struct TestRunnerView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverEnabled
    @Environment(\.appearsActive) private var appearsActive
    let run: TestRun
    var closeGuard: TestRunCloseGuard?
    var onClose: (() -> Void)?
    @State private var index = 0
    @State private var answer = ""
    @State private var judgeResult: JudgeResult?
    @State private var autoAdvance: TestAutoAdvanceCountdown?
    @State private var pendingAnswers: [PendingSessionAnswer] = []
    @State private var isReviewing = false
    @State private var notice: String?
    @State private var tally = TestSessionTally()
    @State private var isCompleted = false
    @State private var completedTodayCount: Int?
    @FocusState private var isAnswerFocused: Bool

    private var question: SessionQuestion? {
        run.questions.indices.contains(index) ? run.questions[index] : nil
    }

    var body: some View {
        if isCompleted {
            TestCompletionView(modeTitle: run.session.modeRaw, tally: tally, completedTodayCount: completedTodayCount, onClose: closeRunner)
                .frame(minWidth: 760, minHeight: 640)
        } else if isReviewing {
            ScrollView {
                TestAnswerReviewView(answers: $pendingAnswers, allowsAcceptedAlias: true, notice: notice, onFinish: finishReview)
            }
            .padding(30)
            .frame(minWidth: 760, minHeight: 640)
        } else if let question {
            content(question)
        } else {
            ContentUnavailableView("출제 문항이 없습니다", systemImage: "exclamationmark.triangle")
                .padding(30)
        }
    }

    private func content(_ question: SessionQuestion) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                TestProgressHeader(
                    modeTitle: run.session.modeRaw,
                    index: index,
                    total: run.questions.count,
                    reducedQuestionCount: run.session.wasReduced ? run.questions.count : nil
                )
                TestPromptCard(question: question)

                if question.format == .multipleChoice {
                    multipleChoiceGrid(question)
                } else {
                    TextField("답안을 입력하세요", text: $answer)
                        .textFieldStyle(.roundedBorder)
                        .font(.title2)
                        .controlSize(.large)
                        .frame(minHeight: 48)
                        .focused($isAnswerFocused)
                        .onSubmit(submitForJudgement)
                        .disabled(judgeResult != nil)
                }

                if let judgeResult {
                    resultPanel(judgeResult, question: question)
                } else {
                    HStack(spacing: 12) {
                        if question.format == .typed {
                            Button("제출", action: submitForJudgement)
                                .buttonStyle(.borderedProminent)
                                .controlSize(.large)
                                .keyboardShortcut(.defaultAction)
                        }
                        Button("모름") {
                            show(JudgeResult(automaticResult: .unknown, matchedMeaningID: nil, isTypoSuggestion: false))
                        }
                        .controlSize(.large)
                        Spacer()
                        Text(question.format == .multipleChoice ? "1–4 선택 · Return 확정" : "Return 제출")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let notice {
                    Label(notice, systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .padding(30)
        .frame(minWidth: 760, minHeight: 640)
        .defaultFocus($isAnswerFocused, true)
        #if os(macOS)
        .background(
            TestKeyCaptureView(
                isActive: question.format == .multipleChoice || judgeResult != nil,
                onReturn: handleReturnKey,
                onDigit: { value in selectChoice(at: value - 1) }
            )
        )
        #endif
        .task(id: autoAdvance?.id) {
            guard let countdown = autoAdvance else { return }
            try? await Task.sleep(for: countdown.delay)
            guard !Task.isCancelled, autoAdvance?.id == countdown.id else { return }
            advance()
        }
        .onChange(of: appearsActive) { _, isActive in
            // Never move on while the window is not in front; the manual advance stays.
            if !isActive {
                autoAdvance = nil
            }
        }
        .onAppear {
            updateKeyboardFocus(for: question)
        }
        .onChange(of: index) { _, _ in
            if let nextQuestion = self.question {
                updateKeyboardFocus(for: nextQuestion)
            }
        }
        .onKeyPress(characters: .decimalDigits) { press in
            guard let character = press.characters.first,
                  let value = Int(String(character)),
                  (1...4).contains(value) else { return .ignored }
            return selectChoice(at: value - 1) ? .handled : .ignored
        }
    }

    @ViewBuilder
    private func multipleChoiceGrid(_ question: SessionQuestion) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            ForEach(Array(question.choices.enumerated()), id: \.element.id) { offset, option in
                ChoiceOptionButton(
                    number: offset + 1,
                    label: option.label,
                    appearance: .resolve(option: option, selectedAnswer: answer, isJudged: judgeResult != nil)
                ) {
                    selectChoice(option)
                }
                .disabled(judgeResult != nil)
                .keyboardShortcut(KeyEquivalent(Character("\(offset + 1)")), modifiers: [])
            }
        }
    }

    @ViewBuilder
    private func resultPanel(_ result: JudgeResult, question: SessionQuestion) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            JudgementBanner(result: result)
            AnswerComparisonView(question: question, submittedAnswer: displayedAnswer(for: question))
            Divider()
            TestAutoAdvanceControls(
                countdown: autoAdvance,
                isLastQuestion: index + 1 == run.questions.count,
                onAdvance: advance
            )
            .id(autoAdvance?.id)
            Text("Return 다음 · 판정은 테스트 끝의 답안 검토에서 바로잡습니다")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: VocabMetrics.panelCornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: VocabMetrics.panelCornerRadius, style: .continuous)
                .stroke(result.automaticResult.tint.opacity(0.35), lineWidth: 1)
        }
    }

    private func submitForJudgement() {
        guard let question, judgeResult == nil else { return }
        if question.format == .multipleChoice, answer.isEmpty {
            notice = "선택지를 먼저 고르세요."
            return
        }
        show(LearningCoordinator(context: context).judge(answer: answer, for: question))
    }

    private func show(_ result: JudgeResult) {
        judgeResult = result
        notice = nil
        isAnswerFocused = false
        autoAdvance = TestAutoAdvancePolicy.countdown(for: result.automaticResult, isVoiceOverEnabled: isVoiceOverEnabled)
        closeGuard?.unsavedAnswerCount = pendingAnswers.count + 1
    }

    private func selectChoice(at offset: Int) -> Bool {
        guard let question,
              question.format == .multipleChoice,
              judgeResult == nil,
              question.choices.indices.contains(offset) else { return false }
        selectChoice(question.choices[offset])
        return true
    }

    private func selectChoice(_ option: MultipleChoiceOption) {
        answer = option.id.uuidString
        notice = nil
        submitForJudgement()
    }

    private func displayedAnswer(for question: SessionQuestion) -> String {
        guard question.format == .multipleChoice else { return answer.isEmpty ? "(입력 없음)" : answer }
        return question.choices.first { $0.id.uuidString == answer }?.label ?? "(선택 없음)"
    }

    private func handleReturnKey() -> Bool {
        if judgeResult != nil {
            advance()
            return true
        }
        guard question?.format == .multipleChoice else { return false }
        submitForJudgement()
        return true
    }

    /// Holds the judged answer in memory and moves on; nothing is saved until
    /// the review finishes.
    private func advance() {
        guard let judgeResult, let question else { return }
        autoAdvance = nil
        pendingAnswers.append(PendingSessionAnswer(question: question, answer: answer, judgement: judgeResult))
        closeGuard?.unsavedAnswerCount = pendingAnswers.count
        answer = ""
        self.judgeResult = nil
        notice = nil
        if index + 1 == run.questions.count {
            isReviewing = true
        } else {
            index += 1
            updateKeyboardFocus(for: run.questions[index])
        }
    }

    private func finishReview() {
        let coordinator = LearningCoordinator(context: context)
        let completionDate = Date.now
        do {
            try coordinator.completeSession(run.session, answers: pendingAnswers, date: completionDate)
        } catch {
            notice = error.localizedDescription
            return
        }
        tally = TestSessionTally(answers: pendingAnswers)
        // Display only: a failed count must not block a saved completion.
        completedTodayCount = try? coordinator.completedTestCount(onDayOf: completionDate)
        closeGuard?.unsavedAnswerCount = 0
        notice = nil
        isCompleted = true
    }

    private func closeRunner() {
        if let onClose {
            onClose()
        } else {
            dismiss()
        }
    }

    private func updateKeyboardFocus(for question: SessionQuestion) {
        isAnswerFocused = question.format == .typed && judgeResult == nil
    }
}

#if os(macOS)
private struct TestRunnerWindowPresenter: NSViewRepresentable {
    @Binding var run: TestRun?
    let context: ModelContext

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSView {
        NSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.update(run: run, modelContext: self.context)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.closeWindow()
    }

    @MainActor
    final class Coordinator: NSObject, NSWindowDelegate {
        var parent: TestRunnerWindowPresenter
        private weak var window: NSWindow?
        private var presentedRunID: UUID?
        private var closeGuard = TestRunCloseGuard()

        init(parent: TestRunnerWindowPresenter) {
            self.parent = parent
        }

        func update(run: TestRun?, modelContext: ModelContext) {
            guard let run else {
                closeWindow()
                return
            }
            if presentedRunID == run.id, window != nil {
                return
            }
            closeWindow()
            openWindow(for: run, modelContext: modelContext)
        }

        func closeWindow() {
            presentedRunID = nil
            let existing = window
            window = nil
            existing?.delegate = nil
            existing?.close()
        }

        /// The close button and ⌘W ask first while judged answers are unsaved;
        /// closing then discards the test as if it were never taken.
        func windowShouldClose(_ sender: NSWindow) -> Bool {
            let unsavedCount = closeGuard.unsavedAnswerCount
            guard unsavedCount > 0 else { return true }
            let alert = NSAlert()
            alert.messageText = "테스트를 닫을까요?"
            alert.informativeText = "답안 \(unsavedCount)개가 저장되지 않으며, 완료한 테스트로 집계되지 않습니다."
            alert.addButton(withTitle: "계속 풀기")
            let discardButton = alert.addButton(withTitle: "닫기")
            discardButton.hasDestructiveAction = true
            Task { @MainActor [weak self, weak sender] in
                guard let sender else { return }
                let response = await alert.beginSheetModal(for: sender)
                guard response == .alertSecondButtonReturn else { return }
                self?.closeGuard.unsavedAnswerCount = 0
                sender.close()
            }
            return false
        }

        func windowWillClose(_ notification: Notification) {
            presentedRunID = nil
            window = nil
            parent.run = nil
        }

        private func openWindow(for run: TestRun, modelContext: ModelContext) {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 840, height: 760),
                styleMask: [.titled, .closable, .resizable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            window.title = "Vocab 테스트"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.minSize = NSSize(width: 760, height: 640)
            let closeGuard = TestRunCloseGuard()
            self.closeGuard = closeGuard
            window.contentViewController = NSHostingController(
                rootView: TestRunnerView(run: run, closeGuard: closeGuard) { [weak window] in
                    window?.close()
                }
                .modelContext(modelContext)
                .frame(minWidth: 760, idealWidth: 840, minHeight: 640, idealHeight: 760)
            )
            positionWindowAboveDock(window)
            window.makeKeyAndOrderFront(nil)

            self.window = window
            presentedRunID = run.id
        }

        private func positionWindowAboveDock(_ window: NSWindow) {
            guard let screen = NSScreen.main else {
                window.center()
                return
            }
            let visibleFrame = screen.visibleFrame
            let frame = window.frame
            let centeredX = visibleFrame.midX - frame.width / 2
            let raisedCenterY = visibleFrame.midY - frame.height / 2 + 90
            let maximumY = visibleFrame.maxY - frame.height - 24
            let minimumY = visibleFrame.minY + 80
            let originY = min(max(raisedCenterY, minimumY), maximumY)
            window.setFrameOrigin(NSPoint(x: centeredX, y: originY))
        }
    }
}

private struct TestKeyCaptureView: NSViewRepresentable {
    let isActive: Bool
    let onReturn: () -> Bool
    let onDigit: (Int) -> Bool

    func makeNSView(context: Context) -> KeyCaptureNSView {
        KeyCaptureNSView()
    }

    func updateNSView(_ nsView: KeyCaptureNSView, context: Context) {
        nsView.isActive = isActive
        nsView.onReturn = onReturn
        nsView.onDigit = onDigit
        Task { @MainActor [weak nsView] in
            guard let nsView, isActive, nsView.window?.firstResponder !== nsView else { return }
            nsView.window?.makeFirstResponder(nsView)
        }
    }

    final class KeyCaptureNSView: NSView {
        var isActive = false
        var onReturn: (() -> Bool)?
        var onDigit: ((Int) -> Bool)?

        override var acceptsFirstResponder: Bool { true }

        override var focusRingType: NSFocusRingType {
            get { .none }
            set {}
        }

        override func keyDown(with event: NSEvent) {
            guard isActive,
                  !event.modifierFlags.contains(.command),
                  !event.modifierFlags.contains(.control),
                  !event.modifierFlags.contains(.option) else {
                super.keyDown(with: event)
                return
            }
            if [36, 76].contains(event.keyCode), onReturn?() == true {
                return
            }
            if let character = event.charactersIgnoringModifiers?.first,
               let value = Int(String(character)),
               (1...4).contains(value),
               onDigit?(value) == true {
                return
            }
            super.keyDown(with: event)
        }
    }
}
#endif
