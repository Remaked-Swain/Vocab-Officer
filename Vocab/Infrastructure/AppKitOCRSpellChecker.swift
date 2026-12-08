import AppKit

/// English spelling verdicts from the system spell checker. `NSSpellChecker`
/// is main-actor bound; callers batch the headwords they have not yet seen.
struct AppKitOCRSpellChecker: OCRSpellChecking {
    func verdicts(for terms: [String]) async -> [String: OCRSpellingVerdict] {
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
