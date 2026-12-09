import Foundation
import Observation

/// Keeps the review items of the OCR text current. Evidence comes from the
/// last recognition, the library index is rebuilt only when the store
/// revision changes, spelling verdicts are cached per word, and the analysis
/// itself runs off the main actor, coalescing rapid edits.
@MainActor
@Observable
final class OCRReviewSession {
    /// Analyzed items minus the ones the reviewer confirmed away.
    private(set) var items: [OCRReviewItem] = []
    /// Items that still need the reviewer: suspicions and library notices.
    private(set) var reviewCount = 0
    /// Changes OCR made on its own (wrap joins, removed hanja).
    private(set) var automaticChangeCount = 0

    @ObservationIgnored private var analyzedItems: [OCRReviewItem] = []
    @ObservationIgnored private var dismissedKeys: Set<String> = []
    @ObservationIgnored private var evidenceByLine: [String: OCRRowEvidence] = [:]
    @ObservationIgnored private var library = OCRLibraryIndex.empty
    @ObservationIgnored private var libraryRevision: Int?
    @ObservationIgnored private var spelling: [String: OCRSpellingVerdict] = [:]
    @ObservationIgnored private var latestText = ""
    @ObservationIgnored private var analysis: Task<Void, Never>?
    @ObservationIgnored private let spellChecker: any OCRSpellChecking
    @ObservationIgnored private let debounce: Duration

    init(spellChecker: any OCRSpellChecking, debounce: Duration = .milliseconds(150)) {
        self.spellChecker = spellChecker
        self.debounce = debounce
    }

    /// Adopts a new recognition's evidence and analyzes its text at once.
    func adopt(_ result: OCRVocabularyFormattingResult) {
        evidenceByLine = OCRReviewContext.evidenceByLine(of: result)
        dismissedKeys = []
        schedule(result.text, after: .zero)
    }

    func reset() {
        analysis?.cancel()
        evidenceByLine = [:]
        dismissedKeys = []
        latestText = ""
        analyzedItems = []
        publish()
    }

    /// The reviewer checked the item and kept the line as it is, fixed or
    /// not; it stays away until its line changes. Every kind can be
    /// confirmed, because heuristics such as unstable readings also flag
    /// correct text.
    func dismiss(_ item: OCRReviewItem) {
        dismiss(kind: item.kind, line: item.line, excerpt: item.excerpt)
    }

    /// Confirms in advance an item a reviewer's own fix will raise, such as
    /// the "already in the library" notice after choosing an existing word.
    func dismiss(kind: OCRReviewItem.Kind, line: String, excerpt: String) {
        dismissedKeys.insert(OCRReviewItem.dismissalKey(kind: kind, line: line, excerpt: excerpt))
        publish()
    }

    func needsLibrary(at revision: Int) -> Bool {
        libraryRevision != revision
    }

    func useLibrary(_ index: OCRLibraryIndex, revision: Int) {
        library = index
        libraryRevision = revision
        schedule(latestText, after: .zero)
    }

    func textDidChange(_ text: String) {
        schedule(text, after: debounce)
    }

    private func schedule(_ text: String, after delay: Duration) {
        latestText = text
        analysis?.cancel()
        guard !text.isEmpty else {
            analyzedItems = []
            publish()
            return
        }
        let library = library
        let evidenceByLine = evidenceByLine
        analysis = Task {
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            guard !Task.isCancelled else { return }
            // Headwords first; then the readings of misspelled ones, so a
            // fix is offered only when it is itself a known spelling.
            await checkSpelling(of: await Self.headwords(in: text))
            guard !Task.isCancelled else { return }
            let headwordContext = OCRReviewContext(evidenceByLine: evidenceByLine, library: library, spelling: spelling)
            await checkSpelling(of: await Self.readingCandidates(in: text, context: headwordContext))
            guard !Task.isCancelled else { return }
            let context = OCRReviewContext(evidenceByLine: evidenceByLine, library: library, spelling: spelling)
            let items = await Self.analyze(text, context: context)
            guard !Task.isCancelled else { return }
            analyzedItems = items
            publish()
        }
    }

    /// Checks only words not judged before in this session.
    private func checkSpelling(of terms: [String]) async {
        let unchecked = Array(Set(terms).subtracting(spelling.keys))
        guard !unchecked.isEmpty else { return }
        let checked = await spellChecker.verdicts(for: unchecked)
        spelling.merge(checked) { _, new in new }
    }

    private func publish() {
        items = analyzedItems.filter { !dismissedKeys.contains($0.dismissalKey) }
        automaticChangeCount = items.filter(\.isAutomaticChange).count
        reviewCount = items.count - automaticChangeCount
    }

    @concurrent
    private nonisolated static func headwords(in text: String) async -> [String] {
        OCRReviewAnalyzer.headwords(in: text)
    }

    @concurrent
    private nonisolated static func readingCandidates(in text: String, context: OCRReviewContext) async -> [String] {
        OCRReviewAnalyzer.readingCandidates(in: text, context: context)
    }

    @concurrent
    private nonisolated static func analyze(_ text: String, context: OCRReviewContext) async -> [OCRReviewItem] {
        OCRReviewAnalyzer.analyze(text, context: context)
    }
}
