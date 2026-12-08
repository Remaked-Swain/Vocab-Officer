import Foundation
import Observation

/// Keeps the review items of the OCR text current. Evidence comes from the
/// last recognition, the library index is rebuilt only when the store
/// revision changes, spelling verdicts are cached per headword, and the
/// analysis itself runs off the main actor, coalescing rapid edits.
@MainActor
@Observable
final class OCRReviewSession {
    private(set) var items: [OCRReviewItem] = []
    /// Suspicions and automatic joins, prepared with `items` so a view
    /// filters nothing while rendering.
    private(set) var filteredItems: [OCRReviewItem] = []
    private(set) var suspicionCount = 0
    private(set) var autoJoinCount = 0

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
        schedule(result.text, after: .zero)
    }

    func reset() {
        analysis?.cancel()
        evidenceByLine = [:]
        latestText = ""
        publish([])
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
            publish([])
            return
        }
        let library = library
        let evidenceByLine = evidenceByLine
        let spellChecker = spellChecker
        let knownSpelling = spelling
        analysis = Task {
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            guard !Task.isCancelled else { return }
            let terms = await Self.headwords(in: text)
            let unchecked = Array(Set(terms).subtracting(knownSpelling.keys))
            let checked = unchecked.isEmpty ? [:] : await spellChecker.verdicts(for: unchecked)
            guard !Task.isCancelled else { return }
            spelling.merge(checked) { _, new in new }
            let context = OCRReviewContext(evidenceByLine: evidenceByLine, library: library, spelling: spelling)
            let items = await Self.analyze(text, context: context)
            guard !Task.isCancelled else { return }
            publish(items)
        }
    }

    private func publish(_ items: [OCRReviewItem]) {
        self.items = items
        filteredItems = items.filter(\.isShownWhenFiltered)
        suspicionCount = items.filter(\.isSuspicion).count
        autoJoinCount = items.filter { $0.kind == .autoJoinedWrap }.count
    }

    @concurrent
    private nonisolated static func headwords(in text: String) async -> [String] {
        OCRReviewAnalyzer.headwords(in: text)
    }

    @concurrent
    private nonisolated static func analyze(_ text: String, context: OCRReviewContext) async -> [OCRReviewItem] {
        OCRReviewAnalyzer.analyze(text, context: context)
    }
}
