import AppKit

/// English spelling verdicts from the system spell checker. `NSSpellChecker`
/// is main-actor bound, so headwords are checked in small batches, each its
/// own short main-actor hop, keeping a 100-row page from blocking input.
struct AppKitOCRSpellChecker: OCRSpellChecking {
    private static let batchSize = 10

    func verdicts(for terms: [String]) async -> [String: OCRSpellingVerdict] {
        var verdicts: [String: OCRSpellingVerdict] = [:]
        for start in stride(from: 0, to: terms.count, by: Self.batchSize) {
            if Task.isCancelled {
                break
            }
            let batch = Array(terms[start..<min(start + Self.batchSize, terms.count)])
            let checked = await Self.check(batch)
            verdicts.merge(checked) { _, new in new }
        }
        return verdicts
    }

    private static func check(_ terms: [String]) async -> [String: OCRSpellingVerdict] {
        await MainActor.run {
            let checker = NSSpellChecker.shared
            var verdicts: [String: OCRSpellingVerdict] = [:]
            for term in terms where verdicts[term] == nil {
                let misspelled = checker.checkSpelling(
                    of: term,
                    startingAt: 0,
                    language: "en",
                    wrap: false,
                    inSpellDocumentWithTag: 0,
                    wordCount: nil
                )
                guard misspelled.location != NSNotFound else {
                    verdicts[term] = OCRSpellingVerdict(isKnown: true, guesses: [])
                    continue
                }
                let guesses = checker.guesses(
                    forWordRange: NSRange(location: 0, length: (term as NSString).length),
                    in: term,
                    language: "en",
                    inSpellDocumentWithTag: 0
                ) ?? []
                verdicts[term] = OCRSpellingVerdict(isKnown: false, guesses: Array(guesses.prefix(3)))
            }
            return verdicts
        }
    }
}
