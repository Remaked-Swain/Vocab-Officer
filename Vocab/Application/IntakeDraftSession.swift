import Foundation
import Observation
import SwiftData

enum IntakeMode: String, CaseIterable, Identifiable {
    case paste = "붙여넣기"
    case image = "이미지 OCR"
    case manual = "직접 입력"

    var id: String { rawValue }
}

/// The unsaved intake. The root owns it, so moving to another page and back
/// keeps the text, its corrections and the aids until they are saved.
@MainActor
@Observable
final class IntakeDraftSession {
    var mode: IntakeMode = .paste {
        didSet {
            guard mode != oldValue else { return }
            if mode == .image {
                review.textDidChange(pastedText)
            } else {
                suspectedMissingNumbers = []
            }
            refreshAnalysis()
        }
    }
    var pastedText = "" {
        didSet {
            guard pastedText != oldValue else { return }
            refreshAnalysis()
            if mode == .image { review.textDidChange(pastedText) }
        }
    }
    var manualDrafts = IntakeDraftSession.emptyManualDrafts
    private(set) var pasteAnalysis = PasteAnalysis.empty
    private(set) var message: String?
    private(set) var isError = false
    private(set) var isRecognizingText = false
    /// The applied correction as display rows, current with the text.
    private(set) var correctionItems: [IntakeCorrectionItem] = []

    let review: OCRReviewSession

    @ObservationIgnored private var suspectedMissingNumbers: [String] = []
    @ObservationIgnored private var correction: IntakeCorrection?
    @ObservationIgnored private var existingWords: [IntakeExistingWord] = []
    @ObservationIgnored private var beforeCorrection: (text: String, missingNumbers: [String])?

    init(spellChecker: any OCRSpellChecking) {
        review = OCRReviewSession(spellChecker: spellChecker)
    }

    static var emptyManualDrafts: [WordDraft] { (0..<20).map { _ in WordDraft() } }

    var hasCorrection: Bool { !correctionItems.isEmpty }

    /// Aids to store with the text's words.
    var memoryAids: [String: DraftMemoryAid] { correction?.aids ?? [:] }

    func show(_ message: String, isError: Bool = false) {
        self.message = message
        self.isError = isError
    }

    func clear() {
        discardCorrection()
        suspectedMissingNumbers = []
        pastedText = ""
        manualDrafts = Self.emptyManualDrafts
        message = nil
        review.reset()
        // An already empty text changes nothing, but a failed recognition may
        // have left its own status.
        refreshAnalysis()
    }

    // MARK: OCR

    func beginRecognition() {
        isRecognizingText = true
        suspectedMissingNumbers = []
    }

    func finishRecognition(_ result: OCRVocabularyFormattingResult, pageCount: Int) {
        isRecognizingText = false
        discardCorrection()
        suspectedMissingNumbers = result.suspectedMissingNumbers
        review.adopt(result)
        pastedText = result.text
        refreshAnalysis()
        show("\(pageCount)장 이미지에서 OCR 텍스트를 추출했습니다. 저장 전 원본 캡쳐본과 대조하세요.")
    }

    func failRecognition(_ error: any Error) {
        isRecognizingText = false
        show(error.localizedDescription, isError: true)
        // An empty editor shows the OCR outcome instead of the paste prompt
        // (which read as if typing were the problem); existing text keeps its
        // own analysis so it stays reviewable and saveable.
        if pastedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            pasteAnalysis = .ocrFailed
        }
    }

    // MARK: Correction by file

    func request(in container: ModelContainer) async throws -> IntakeRequestFile {
        let lines = IntakeCorrection.lines(of: pastedText)
        let missingNumbers = pasteAnalysis.missingNumbers
        let hints = review.items.map {
            IntakeRequestFile.Hint(line: $0.line, reason: $0.reason, excerpt: $0.excerpt)
        }
        // A line the parser cannot read yet has no headword to look up.
        let terms = lines.compactMap { (try? DailyIntakePasteParser.parse($0))?.first?.term }
        return IntakeRequestFile(
            lines: lines,
            suspectedMissingNumbers: missingNumbers,
            hints: hints,
            existingWords: try await VocabLibraryReadModel.intakeExistingWords(for: terms, in: container)
        )
    }

    /// Replaces the text with the corrected rows; an unusable file changes
    /// nothing. Saving stays the user's step.
    func apply(_ file: IntakeResultFile, in container: ModelContainer) async throws {
        let text = pastedText
        let correction = try IntakeCorrection(file, correcting: text)
        let existingWords = try await VocabLibraryReadModel.intakeExistingWords(
            for: correction.rows.map(\.term), in: container
        )
        guard pastedText == text else { throw IntakeCorrectionError.inputChanged }
        beforeCorrection = (text, suspectedMissingNumbers)
        self.correction = correction
        self.existingWords = existingWords
        // The corrector compared the original page, and the new lines carry
        // no printed numbers to compare.
        suspectedMissingNumbers = []
        pastedText = correction.text
        refreshAnalysis()
        show("교정 결과를 적용했습니다. 아래 목록을 확인한 뒤 저장하세요.")
    }

    func undoCorrection() {
        guard let beforeCorrection else { return }
        discardCorrection()
        suspectedMissingNumbers = beforeCorrection.missingNumbers
        pastedText = beforeCorrection.text
        refreshAnalysis()
        show("교정 결과를 적용하기 전으로 되돌렸습니다.")
    }

    /// Rereads the stored words after a library change, because an aid must
    /// cover the meanings its word has at the save.
    func reloadExistingWords(in container: ModelContainer) async {
        guard let correction else { return }
        // A failed read keeps the last words; the save checks coverage again.
        guard let words = try? await VocabLibraryReadModel.intakeExistingWords(
            for: correction.rows.map(\.term), in: container
        ), self.correction == correction else { return }
        existingWords = words
        refreshCorrectionItems()
    }

    private func discardCorrection() {
        correction = nil
        existingWords = []
        beforeCorrection = nil
        correctionItems = []
    }

    // MARK: Derived state

    private func refreshAnalysis() {
        pasteAnalysis = PasteAnalysis(
            pastedText,
            suspectedMissingNumbers: mode == .image ? suspectedMissingNumbers : []
        )
        refreshCorrectionItems()
    }

    private func refreshCorrectionItems() {
        guard let correction else { return }
        correctionItems = IntakeCorrectionItem.items(
            of: correction, drafts: pasteAnalysis.drafts, existingWords: existingWords
        )
    }
}

/// The intake text read once per change.
struct PasteAnalysis {
    static let empty = PasteAnalysis(status: "단어를 한 개 이상 붙여넣으세요.")
    static let ocrFailed = PasteAnalysis(
        status: "이미지에서 단어를 가져오지 못했습니다. 위 안내를 확인한 뒤 이미지를 다시 선택하거나 직접 붙여넣으세요."
    )

    let drafts: [WordDraft]
    let status: String
    let isReady: Bool
    let missingNumbers: [String]

    private init(status: String) {
        drafts = []
        self.status = status
        isReady = false
        missingNumbers = []
    }

    init(_ text: String, suspectedMissingNumbers: [String]) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            self = .empty
            return
        }
        let ocrResult = OCRVocabularyFormattingResult(text: text, suspectedMissingNumbers: suspectedMissingNumbers)
        var seen: Set<String> = []
        let numbers = (IntakeNumberSequenceAnalyzer.missingNumbers(in: text)
            + ocrResult.unresolvedMissingNumbers(in: text)).filter { seen.insert($0).inserted }
        missingNumbers = numbers
        let suffix = numbers.isEmpty ? "" : " 누락 의심 번호: \(numbers.joined(separator: ", "))"
        do {
            drafts = try DailyIntakePasteParser.parse(text)
            status = "\(drafts.count)개가 확인되었습니다. 단어장에 저장할 수 있습니다.\(suffix)"
            isReady = true
        } catch {
            drafts = []
            status = "\(error.localizedDescription)\(suffix)"
            isReady = false
        }
    }
}
