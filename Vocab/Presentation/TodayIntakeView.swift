import AppKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct TodayIntakeView: View {
    private enum IntakeMode: String, CaseIterable, Identifiable {
        case paste = "붙여넣기"
        case image = "이미지 OCR"
        case manual = "직접 입력"

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .paste: "doc.on.clipboard"
            case .image: "text.viewfinder"
            case .manual: "tablecells"
            }
        }
    }

    @Environment(\.modelContext) private var context
    @Environment(\.vocabStoreRevision) private var storeRevision
    @State private var mode: IntakeMode = .paste
    @State private var review = OCRReviewSession(spellChecker: AppKitOCRSpellChecker())
    @State private var editorReveal: IntakeTextReveal?
    @State private var revealedReviewID: OCRReviewItem.ID?
    @State private var pastedText = ""
    @State private var pasteAnalysis = PasteAnalysis.empty
    @State private var drafts = (0..<20).map { _ in WordDraft() }
    @State private var message: String?
    @State private var isError = false
    @State private var isImportingImage = false
    @State private var isRecognizingText = false
    @State private var ocrSuspectedMissingNumbers: [String] = []

    private var filledCount: Int {
        drafts.filter { !$0.term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
    }

    /// The page scrolls as a whole so a small window still reaches the review
    /// list and the save bar instead of clipping them.
    var body: some View {
        ScrollViewReader { page in
            ScrollView {
                content
                    .padding(28)
            }
            // A reveal also brings the editor itself on screen; a nil
            // anchor scrolls only as far as needed, keeping the list near.
            .onChange(of: editorReveal) {
                page.scrollTo(Self.editorScrollID)
            }
        }
        .toolbar {
            ToolbarItem {
                Button {
                    pastedText = ""
                    pasteAnalysis = .empty
                    drafts = (0..<20).map { _ in WordDraft() }
                    message = nil
                    ocrSuspectedMissingNumbers = []
                    review.reset()
                } label: {
                    Label("입력 내용 비우기", systemImage: "eraser")
                }
                .help("입력 내용 비우기")
            }
        }
        .onChange(of: pastedText) {
            updatePasteAnalysis()
            if mode == .image {
                review.textDidChange(pastedText)
            }
        }
        .task(id: ReviewLibraryKey(storeRevision: storeRevision, isReviewing: mode == .image)) {
            await loadReviewLibrary()
        }
        .onChange(of: mode) { _, newMode in
            if newMode != .image {
                ocrSuspectedMissingNumbers = []
            } else {
                review.textDidChange(pastedText)
            }
            updatePasteAnalysis()
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Picker("입력 방법", selection: $mode) {
                    ForEach(IntakeMode.allCases) { mode in
                        Label(mode.rawValue, systemImage: mode.symbol).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.large)
                .frame(maxWidth: 430)
                Spacer()
            }
            Text("필요한 만큼 등록하세요. 같은 표제어는 새 뜻만 합쳐지고 최초 등록일은 유지됩니다.")
                .font(.callout)
                .foregroundStyle(.secondary)

            IntakeSchedulePanel()

            FeedbackPanel(items: feedbackItems)
                .accessibilityLabel("입력 상태 안내")

            switch mode {
            case .paste:
                pasteEntry
            case .image:
                imageEntry
            case .manual:
                manualEntry
            }
        }
    }

    private var imageEntry: some View {
        VStack(alignment: .leading, spacing: 14) {
            GroupBox("단어장 캡쳐본에서 텍스트 추출") {
                VStack(alignment: .leading, spacing: 12) {
                    Text("이미지를 여러 장 선택하면 macOS Vision OCR로 로컬에서 추출한 뒤 앱 입력 형식으로 정리합니다. 저장 전 인식 결과를 원본과 대조하세요.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                    HStack {
                        Button {
                            isImportingImage = true
                        } label: {
                            Label(isRecognizingText ? "텍스트 추출 중..." : "이미지 선택", systemImage: "photo.on.rectangle")
                        }
                        .controlSize(.large)
                        .disabled(isRecognizingText)
                        if isRecognizingText {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                    intakeTextEditor(accessibilityLabel: "OCR 추출 결과 검수 입력창")
                    reviewSection
                }
                .padding(10)
            }

            parsedSaveBar(title: "검수한 단어 저장")
        }
        .fileImporter(
            isPresented: $isImportingImage,
            allowedContentTypes: [.image],
            allowsMultipleSelection: true
        ) { result in
            handleImageImport(result)
        }
    }

    // MARK: OCR review

    private static let editorScrollID = "intakeEditor"
    private static let editorHeight: CGFloat = 360
    private static let manualTableHeight: CGFloat = 440
    /// A short list shows in full; a longer one scrolls inside this height,
    /// so applying a fix keeps the reviewer's place instead of paging.
    private static let reviewListHeight: CGFloat = 320
    private static let unscrolledReviewItemLimit = 5
    private static let reviewTermWidth: CGFloat = 140

    @ViewBuilder
    private var reviewSection: some View {
        let items = review.items
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text("검토 필요 항목 \(review.reviewCount)개")
                    .font(.headline)
                if review.automaticChangeCount > 0 {
                    Text("자동 수정 \(review.automaticChangeCount)개")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            if items.count > Self.unscrolledReviewItemLimit {
                ScrollView {
                    reviewRows(items)
                }
                .frame(height: Self.reviewListHeight)
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(.quaternary, lineWidth: 1)
                }
            } else if !items.isEmpty {
                reviewRows(items)
            } else if !pastedText.isEmpty {
                Text("자동으로 찾은 의심 항목이 없습니다. 저장 전 원본과 대조하세요.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("OCR 검토 필요 항목")
    }

    private func reviewRows(_ items: [OCRReviewItem]) -> some View {
        LazyVStack(alignment: .leading, spacing: 2) {
            ForEach(items) { item in
                reviewRow(item)
            }
        }
    }

    /// Each row names its headword and, when clicked, selects its line in the
    /// editor and scrolls there, so the reviewer never searches the text.
    private func reviewRow(_ item: OCRReviewItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(item.term)
                .font(.system(.body, design: .monospaced).weight(.semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: Self.reviewTermWidth, alignment: .leading)
                .help(item.term)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(item.field == .headword ? "표제어" : "뜻") · \(item.reason)")
                    .font(.callout)
                    .foregroundStyle(item.isSuspicion ? .primary : .secondary)
                Text(item.excerpt)
                    .font(.system(.body, design: .monospaced))
            }
            Spacer()
            ForEach(item.fixes, id: \.label) { fix in
                Button(item.isAutomaticChange ? "되돌리기: \(fix.label)" : "적용: \(fix.label)") {
                    apply(fix, of: item)
                }
            }
            Button("확인") {
                review.dismiss(item)
            }
            .help("확인했으면 목록에서 지웁니다")
        }
        .padding(8)
        .background(
            item.id == revealedReviewID ? AnyShapeStyle(.selection.opacity(0.25)) : AnyShapeStyle(.clear),
            in: RoundedRectangle(cornerRadius: 8)
        )
        .contentShape(Rectangle())
        .onTapGesture { reveal(item) }
        .help("눌러서 입력창의 해당 줄로 이동")
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "입력창에서 보기") { reveal(item) }
    }

    private func reveal(_ item: OCRReviewItem) {
        guard let range = OCRReviewAnalyzer.lineRange(of: item, in: pastedText) else {
            message = "'\(item.term)' 줄이 바뀌었습니다. 목록이 갱신되면 다시 시도하세요."
            isError = true
            return
        }
        revealedReviewID = item.id
        editorReveal = IntakeTextReveal(id: (editorReveal?.id ?? 0) + 1, range: range)
    }

    private func apply(_ fix: OCRReviewFix, of item: OCRReviewItem) {
        guard let updated = OCRReviewAnalyzer.applying(fix, of: item, to: pastedText) else {
            message = "'\(item.term)' 줄이 바뀌어 제안을 적용하지 않았습니다. 목록이 갱신되면 다시 시도하세요."
            isError = true
            return
        }
        if item.kind == .newWordNearExisting {
            // Choosing the existing word is the confirmation; its merge
            // notice would only ask again.
            // The notice's excerpt is the new headword, i.e. the fix label.
            review.dismiss(kind: .existingWord, line: fix.replacementLine, excerpt: fix.label)
        }
        pastedText = updated
    }

    /// Rebuilds the library index off the main actor only when the store
    /// changed since the last build and the OCR review is showing.
    private func loadReviewLibrary() async {
        guard mode == .image, review.needsLibrary(at: storeRevision) else { return }
        let revision = storeRevision
        // A failed read keeps the previous index: review then misses only
        // library matches, and the next store revision retries.
        guard let index = try? await VocabLibraryReadModel.ocrReviewLibrary(in: context.container),
              !Task.isCancelled else {
            return
        }
        review.useLibrary(index, revision: revision)
    }

    private var pasteEntry: some View {
        VStack(alignment: .leading, spacing: 14) {
            GroupBox("단어 일괄 붙여넣기") {
                VStack(alignment: .leading, spacing: 12) {
                    Text("형식: 0001-well-known-널리 알려진 또는 sample<TAB>표본, 예시")
                        .font(.body)
                        .foregroundStyle(.secondary)
                    intakeTextEditor(accessibilityLabel: "단어 일괄 붙여넣기 입력창")
                }
                .padding(10)
            }

            parsedSaveBar(title: "붙여넣은 단어 저장")
        }
    }

    private static let editorFont = NSFont.monospacedSystemFont(
        ofSize: NSFont.preferredFont(forTextStyle: .title3).pointSize,
        weight: .regular
    )

    private func intakeTextEditor(accessibilityLabel: String) -> some View {
        IntakeTextView(
            text: $pastedText,
            reveal: editorReveal,
            font: Self.editorFont,
            accessibilityLabel: accessibilityLabel
        )
            .padding(10)
            // Fixed inside the page scroll: the editor scrolls its own text.
            .frame(height: Self.editorHeight)
            .background(.background, in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(.quaternary, lineWidth: 1)
            }
            .id(Self.editorScrollID)
    }

    private func parsedSaveBar(title: String) -> some View {
        HStack {
            Text("\(pasteAnalysis.drafts.count)개")
                .font(.title2.monospacedDigit().weight(.semibold))
                .accessibilityLabel("인식된 신규 단어 \(pasteAnalysis.drafts.count)개")
            Spacer()
            Button(title) {
                save(pasteAnalysis.drafts)
            }
            .keyboardShortcut(.return, modifiers: .command)
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .disabled(!pasteAnalysis.isReady)
            .help("⌘Return")
        }
    }

    private var manualEntry: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("필요한 경우 개별 행을 수정하여 입력할 수 있습니다.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(filledCount)개")
                    .font(.title2.monospacedDigit().weight(.semibold))
            }
            Table($drafts) {
                TableColumn("#") { draft in
                    if let index = drafts.firstIndex(where: { $0.id == draft.wrappedValue.id }) {
                        Text("\(index + 1)")
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }
                }
                .width(48)
                TableColumn("English") { $draft in
                    TextField("headword", text: $draft.term)
                        .textFieldStyle(.roundedBorder)
                        .font(.body)
                        .controlSize(.large)
                }
                .width(min: 220)
                TableColumn("한국어 뜻 (쉼표로 구분, 괄호 안 쉼표 제외)") { $draft in
                    TextField("뜻1, 뜻2", text: $draft.meanings)
                        .textFieldStyle(.roundedBorder)
                        .font(.body)
                        .controlSize(.large)
                }
            }
            // The page scrolls, so the table needs its own height.
            .frame(height: Self.manualTableHeight)
            .accessibilityLabel("오늘 신규 단어 직접 입력 표")

            HStack {
                Button("입력 행 20개 추가") {
                    drafts.append(contentsOf: (0..<20).map { _ in WordDraft() })
                }
                .controlSize(.large)
                Spacer()
                Button("입력한 단어 저장") {
                    save(drafts)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .disabled(filledCount == 0)
            }
        }
    }

    private func save(_ values: [WordDraft]) {
        do {
            let result = try LearningCoordinator(context: context).registerWordsWithSummary(values)
            message = VocabularyRegistrationFeedback.successMessage(for: result)
            isError = false
            pastedText = ""
            pasteAnalysis = .empty
            drafts = (0..<20).map { _ in WordDraft() }
            ocrSuspectedMissingNumbers = []
            review.reset()
        } catch {
            message = error.localizedDescription
            isError = true
        }
    }

    private var feedbackItems: [FeedbackItem] {
        var items: [FeedbackItem] = []

        if let message {
            items.append(
                FeedbackItem(
                    text: message,
                    systemImage: isError ? "exclamationmark.triangle" : "checkmark.circle",
                    color: isError ? .red : .green
                )
            )
        }

        switch mode {
        case .paste, .image:
            items.append(
                FeedbackItem(
                    text: pasteAnalysis.status,
                    systemImage: pasteAnalysis.isReady ? "checkmark.circle.fill" : "info.circle",
                    color: pasteAnalysis.isReady ? .green : .secondary
                )
            )
        case .manual:
            items.append(
                FeedbackItem(
                    text: filledCount > 0
                        ? "\(filledCount)개를 단어장에 반영할 수 있습니다."
                        : "단어를 1개 이상 입력하세요.",
                    systemImage: filledCount > 0 ? "checkmark.circle.fill" : "info.circle",
                    color: filledCount > 0 ? .green : .secondary
                )
            )
        }

        return items
    }

    private func updatePasteAnalysis() {
        pasteAnalysis = analyzePaste(
            pastedText,
            additionalMissingNumbers: mode == .image ? ocrSuspectedMissingNumbers : []
        )
    }

    private func analyzePaste(
        _ text: String,
        additionalMissingNumbers: [String] = []
    ) -> PasteAnalysis {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .empty
        }
        let ocrResult = OCRVocabularyFormattingResult(
            text: text,
            suspectedMissingNumbers: additionalMissingNumbers
        )
        let missingNumbers = orderedUnique(
            IntakeNumberSequenceAnalyzer.missingNumbers(in: text) +
            ocrResult.unresolvedMissingNumbers(in: text)
        )
        let suffix = missingNumbers.isEmpty
            ? ""
            : " 누락 의심 번호: \(missingNumbers.joined(separator: ", "))"
        do {
            let drafts = try DailyIntakePasteParser.parse(text)
            return PasteAnalysis(
                drafts: drafts,
                status: "\(drafts.count)개가 확인되었습니다. 단어장에 저장할 수 있습니다.\(suffix)",
                isReady: true
            )
        } catch {
            return PasteAnalysis(
                drafts: [],
                status: "\(error.localizedDescription)\(suffix)",
                isReady: false
            )
        }
    }

    private func handleImageImport(_ result: Result<[URL], Error>) {
        do {
            let urls = try result.get()
            guard !urls.isEmpty else { return }
            isRecognizingText = true
            ocrSuspectedMissingNumbers = []
            Task {
                do {
                    let result = try await recognizeText(from: urls)
                    await MainActor.run {
                        ocrSuspectedMissingNumbers = result.suspectedMissingNumbers
                        review.adopt(result)
                        pastedText = result.text
                        pasteAnalysis = analyzePaste(
                            result.text,
                            additionalMissingNumbers: result.suspectedMissingNumbers
                        )
                        message = "\(urls.count)장 이미지에서 OCR 텍스트를 추출했습니다. 저장 전 원본 캡쳐본과 대조하세요."
                        isError = false
                        isRecognizingText = false
                    }
                } catch {
                    await MainActor.run {
                        message = error.localizedDescription
                        isError = true
                        isRecognizingText = false
                        // An empty editor shows the OCR outcome instead of the
                        // paste prompt (which read as if typing were the
                        // problem); existing text keeps its own analysis so
                        // it stays reviewable and saveable.
                        if pastedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            pasteAnalysis = .ocrFailed
                        }
                    }
                }
            }
        } catch {
            message = error.localizedDescription
            isError = true
        }
    }

    private func recognizeText(from urls: [URL]) async throws -> OCRVocabularyFormattingResult {
        try await Task.detached(priority: .userInitiated) {
            var pages: [[OCRTextToken]] = []
            for url in urls {
                try autoreleasepool {
                    let imageTokens = try OCRTextRecognizer.recognizeTokens(from: url)
                    pages.append(imageTokens)
                }
            }
            guard !pages.allSatisfy(\.isEmpty) else { throw OCRError.noText }
            return try OCRVocabularyFormatter.formatPagesWithDiagnostics(pages)
        }.value
    }

    private func orderedUnique(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for value in values where seen.insert(value).inserted {
            result.append(value)
        }
        return result
    }
}

private struct ReviewLibraryKey: Equatable {
    let storeRevision: Int
    let isReviewing: Bool
}

private struct PasteAnalysis {
    static let empty = PasteAnalysis(drafts: [], status: "단어를 한 개 이상 붙여넣으세요.", isReady: false)
    static let ocrFailed = PasteAnalysis(
        drafts: [],
        status: "이미지에서 단어를 가져오지 못했습니다. 위 안내를 확인한 뒤 이미지를 다시 선택하거나 직접 붙여넣으세요.",
        isReady: false
    )

    let drafts: [WordDraft]
    let status: String
    let isReady: Bool
}
