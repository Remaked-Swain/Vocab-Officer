import Foundation

/// The spelling port: whether a headword is a known English spelling and the
/// checker's guesses when it is not. Implemented in Infrastructure.
protocol OCRSpellChecking: Sendable {
    func verdicts(for terms: [String]) async -> [String: OCRSpellingVerdict]
}

struct OCRSpellingVerdict: Equatable, Sendable {
    let isKnown: Bool
    let guesses: [String]
}

/// A replacement for one whole line of the review text.
struct OCRReviewFix: Equatable, Sendable {
    /// What the fix writes, shown on its button.
    let label: String
    let replacementLine: String
}

/// One line the reviewer should look at, why, and how it could be fixed.
struct OCRReviewItem: Identifiable, Equatable, Sendable {
    enum Field: Equatable, Sendable {
        case headword
        case meaning
    }

    enum Kind: String, Equatable, Sendable {
        /// Automatic: a wrap was joined without a space.
        case autoJoinedWrap
        /// Automatic: a parenthesized hanja gloss was removed.
        case removedHanja
        /// Notice: a correctly spelled new headword is close to an existing one.
        case newWordNearExisting
        /// Notice: the headword is already in the library; meanings merge.
        case existingWord
        case hangulInHeadword
        case confusableGlyphs
        case unknownSpelling
        case lowConfidence
        /// A word Vision's alternatives all read differently, e.g. junk
        /// printed for hanja outside parentheses.
        case unstableReading
        case wrapSpace
        case strayLatinOrDigit
        case unbalancedParenthesis
        case nearExistingMeaning
    }

    /// 1-based line in the review text.
    let lineNumber: Int
    /// The line's headword, which locates the item for the reviewer without
    /// counting lines.
    let term: String
    let field: Field
    let kind: Kind
    let reason: String
    let excerpt: String
    let fixes: [OCRReviewFix]
    /// The line the item was computed on; a fix applies only while the line
    /// is unchanged.
    let line: String

    var id: String { "\(lineNumber)|\(kind.rawValue)|\(excerpt)" }

    /// A change OCR made on its own, listed so it can be undone.
    var isAutomaticChange: Bool {
        kind == .autoJoinedWrap || kind == .removedHanja
    }

    /// A likely recognition error, as opposed to an automatic change or a
    /// notice about the library.
    var isSuspicion: Bool {
        !isAutomaticChange && kind != .newWordNearExisting && kind != .existingWord
    }

    /// Identifies a dismissal across line moves: the same item on the same
    /// line text stays confirmed, and editing the line asks again. The
    /// excerpt keeps two items of one kind on a line apart.
    var dismissalKey: String {
        Self.dismissalKey(kind: kind, line: line, excerpt: excerpt)
    }

    static func dismissalKey(kind: Kind, line: String, excerpt: String) -> String {
        "\(kind.rawValue)|\(line)|\(excerpt)"
    }
}

/// What the analyzer knows beyond the text: the OCR evidence of each output
/// line, the library and cached spelling verdicts.
struct OCRReviewContext: Sendable {
    /// Evidence keyed by the line exactly as OCR produced it; an edited line
    /// loses its evidence and is checked by its text alone.
    let evidenceByLine: [String: OCRRowEvidence]
    let library: OCRLibraryIndex
    /// Keyed by lowercased headword.
    let spelling: [String: OCRSpellingVerdict]

    static func evidenceByLine(of result: OCRVocabularyFormattingResult) -> [String: OCRRowEvidence] {
        let lines = result.text.components(separatedBy: "\n")
        guard lines.count == result.rows.count else { return [:] }
        return Dictionary(zip(lines, result.rows), uniquingKeysWith: { first, _ in first })
    }
}

/// Finds likely OCR errors in reviewed intake text and proposes fixes. Pure:
/// it never edits the text, and every fix is applied only by the reviewer.
/// Cost per line is linear in its length plus index lookups.
enum OCRReviewAnalyzer {
    /// Vision's accurate model reports 1.0, 0.5 or 0.3 for most lines; the
    /// lowest band is where misreads cluster.
    static let lowConfidenceThreshold: Float = 0.4
    static let maximumFixes = 3

    static func headwords(in text: String) -> [String] {
        parsedLines(in: text).map { $0.term.lowercased() }
    }

    static func analyze(_ text: String, context: OCRReviewContext) -> [OCRReviewItem] {
        var items: [OCRReviewItem] = []
        for line in parsedLines(in: text) {
            let evidence = context.evidenceByLine[line.text]
            items += headwordItems(for: line, evidence: evidence, context: context)
            items += meaningItems(for: line, evidence: evidence, context: context)
        }
        return items
    }

    /// The text with the fix's line replaced, or nil when that line changed
    /// since the item was computed.
    static func applying(_ fix: OCRReviewFix, of item: OCRReviewItem, to text: String) -> String? {
        var lines = text.components(separatedBy: "\n")
        let index = item.lineNumber - 1
        guard lines.indices.contains(index), lines[index] == item.line else { return nil }
        lines[index] = fix.replacementLine
        return lines.joined(separator: "\n")
    }

    /// Where the item's line sits in the text, in UTF-16 units for the
    /// editor to select and show; nil when that line changed since the item
    /// was computed. Splits exactly as `applying` does, so CRLF text agrees.
    /// Linear in the text, run once per reveal.
    static func lineRange(of item: OCRReviewItem, in text: String) -> NSRange? {
        let lines = text.components(separatedBy: "\n")
        let index = item.lineNumber - 1
        guard lines.indices.contains(index), lines[index] == item.line else { return nil }
        let location = lines[..<index].reduce(0) { $0 + $1.utf16.count + 1 }
        return NSRange(location: location, length: item.line.utf16.count)
    }

    // MARK: Lines

    struct ParsedLine {
        let number: Int
        let text: String
        let term: String
        let termRange: Range<String.Index>
        let meanings: String
        let meaningsRange: Range<String.Index>

        func replacingTerm(with term: String) -> String {
            text.replacingCharacters(in: termRange, with: term)
        }

        func replacingMeanings(with meanings: String) -> String {
            text.replacingCharacters(in: meaningsRange, with: meanings)
        }
    }

    static func parsedLines(in text: String) -> [ParsedLine] {
        text.components(separatedBy: "\n").enumerated().compactMap { offset, line in
            guard let draft = try? DailyIntakePasteParser.parse(line).first,
                  let meaningsRange = line.range(of: draft.meanings, options: .backwards),
                  let termRange = line.range(of: draft.term, range: line.startIndex..<meaningsRange.lowerBound) else {
                return nil
            }
            return ParsedLine(
                number: offset + 1,
                text: line,
                term: draft.term,
                termRange: termRange,
                meanings: draft.meanings,
                meaningsRange: meaningsRange
            )
        }
    }

    // MARK: Headword

    private static func headwordItems(
        for line: ParsedLine,
        evidence: OCRRowEvidence?,
        context: OCRReviewContext
    ) -> [OCRReviewItem] {
        let term = line.term.lowercased()
        let isInLibrary = context.library.contains(term)
        let isKnownSpelling = context.spelling[term]?.isKnown ?? true
        var items: [OCRReviewItem] = []
        func add(_ kind: OCRReviewItem.Kind, _ reason: String, fixes: [String]) {
            items.append(item(line, .headword, kind, reason, excerpt: line.term, fixes: termFixes(fixes, for: line)))
        }

        if OCRTokenClassifier.containsHangul(term) {
            add(.hangulInHeadword, "표제어에 한글이 섞여 있습니다.", fixes: [])
        }
        if term.contains(where: \.isNumber) {
            add(.confusableGlyphs, "표제어에 숫자가 있습니다. 0/O, 1/l 같은 혼동 글자인지 확인하세요.", fixes: confusableVariants(of: term))
        }
        if isInLibrary {
            add(.existingWord, "이미 단어장에 있는 단어입니다. 새 뜻만 합쳐집니다.", fixes: [])
            return items
        }
        let near = context.library.nearHeadwords(of: term)
        if !isKnownSpelling {
            // Vision's evidence only feeds the fixes of a misspelled word: its
            // alternatives for a correct word are misreads of it (`specify` →
            // `specity`), and an unchecked one is never offered (`tlowing`).
            add(.unknownSpelling, unknownSpellingReason(evidence?.termEvidence), fixes: spellingFixes(for: term, evidence: evidence, near: near, context: context))
        } else if let existing = near.first {
            add(.newWordNearExisting, "새 단어로 등록됩니다. 비슷한 기존 단어: \(existing)", fixes: near)
        }
        return items
    }

    private static func unknownSpellingReason(_ evidence: OCRTokenEvidence?) -> String {
        guard let confidence = evidence?.confidence, confidence < lowConfidenceThreshold else {
            return "사전에 없는 철자입니다."
        }
        return "사전에 없는 철자입니다. 인식 신뢰도도 낮습니다(\(Int(confidence * 100))%)."
    }

    /// Readings worth spell-checking for a misspelled headword: Vision's
    /// alternatives, the other pass's reading and confusable-glyph variants.
    static func readingCandidates(of term: String, evidence: OCRTokenEvidence?) -> [String] {
        let vision = ((evidence?.alternatives ?? []) + [evidence?.otherPassReading].compactMap { $0 }).compactMap(normalizedTerm)
        var candidates: [String] = []
        for candidate in vision + confusableVariants(of: term) where candidate != term && !candidates.contains(candidate) {
            candidates.append(candidate)
        }
        return candidates
    }

    /// Reading candidates of every misspelled headword in the text, for the
    /// spell checker to judge before analysis offers any of them.
    static func readingCandidates(in text: String, context: OCRReviewContext) -> [String] {
        parsedLines(in: text).flatMap { line -> [String] in
            let term = line.term.lowercased()
            guard context.spelling[term]?.isKnown == false, !context.library.contains(term) else { return [] }
            return readingCandidates(of: term, evidence: context.evidenceByLine[line.text]?.termEvidence)
        }
    }

    /// Likely right readings of a misspelled headword, every one a library
    /// headword or a known spelling: checked reading candidates, then near
    /// library headwords, then the spell checker's guesses.
    private static func spellingFixes(
        for term: String,
        evidence: OCRRowEvidence?,
        near: [String],
        context: OCRReviewContext
    ) -> [String] {
        let plausible = readingCandidates(of: term, evidence: evidence?.termEvidence).filter { reading in
            context.library.contains(reading) || context.spelling[reading]?.isKnown == true
        }
        return plausible + near + (context.spelling[term]?.guesses.map { $0.lowercased() } ?? [])
    }

    /// Headwords obtained by swapping one confusable glyph group.
    static func confusableVariants(of term: String) -> [String] {
        let swaps: [(String, String)] = [
            // `fl` merges into `h` at small sizes (`flowing` read as `howing`).
            ("rn", "m"), ("m", "rn"), ("cl", "d"), ("vv", "w"), ("h", "fl"),
            ("1", "l"), ("l", "i"), ("i", "l"), ("0", "o"), ("5", "s")
        ]
        var variants: [String] = []
        for (from, to) in swaps {
            var searchStart = term.startIndex
            while let range = term.range(of: from, range: searchStart..<term.endIndex) {
                let variant = term.replacingCharacters(in: range, with: to)
                if !variants.contains(variant) {
                    variants.append(variant)
                }
                searchStart = range.upperBound
            }
        }
        if term.contains(where: \.isNumber) {
            let allSwapped = String(term.map { character -> Character in
                switch character {
                case "0": "o"
                case "1": "l"
                case "5": "s"
                default: character
                }
            })
            variants.insert(allSwapped, at: 0)
        }
        return variants
    }

    private static func normalizedTerm(_ reading: String) -> String? {
        OCRTokenClassifier.englishTerm(from: OCRTokenClassifier.clean(reading))?.lowercased()
    }

    private static func termFixes(_ candidates: [String], for line: ParsedLine) -> [OCRReviewFix] {
        var fixes: [OCRReviewFix] = []
        for candidate in candidates where candidate != line.term.lowercased() && !candidate.isEmpty {
            guard !fixes.contains(where: { $0.label == candidate }) else { continue }
            fixes.append(OCRReviewFix(label: candidate, replacementLine: line.replacingTerm(with: candidate)))
            if fixes.count == maximumFixes {
                break
            }
        }
        return fixes
    }

    // MARK: Meaning

    private static func meaningItems(
        for line: ParsedLine,
        evidence: OCRRowEvidence?,
        context: OCRReviewContext
    ) -> [OCRReviewItem] {
        var items: [OCRReviewItem] = []
        let meanings = line.meanings
        func add(_ kind: OCRReviewItem.Kind, _ reason: String, excerpt: String, replacing target: String? = nil, with replacement: String? = nil) {
            var fixes: [OCRReviewFix] = []
            if let target, let replacement, let range = meanings.range(of: target) {
                fixes.append(OCRReviewFix(
                    label: replacement,
                    replacementLine: line.replacingMeanings(with: meanings.replacingCharacters(in: range, with: replacement))
                ))
            }
            items.append(item(line, .meaning, kind, reason, excerpt: excerpt, fixes: fixes))
        }

        if let evidence {
            let pieces = evidence.meaningPieces
            let joins = Set(OCRMeaningPieces.wrapJoinIndices(in: pieces))
            for index in pieces.indices.dropFirst() where pieces[index].startsNewLine {
                let before = lastWord(of: pieces[index - 1].text)
                let after = firstWord(of: pieces[index].text)
                if joins.contains(index) {
                    add(.autoJoinedWrap, "줄바꿈을 공백 없이 자동 결합했습니다.", excerpt: before + after, replacing: before + after, with: "\(before) \(after)")
                } else if endsWithHangulSyllable(before), startsWithHangulSyllable(after) {
                    add(.wrapSpace, "줄바꿈 자리의 공백이 단어를 나눴을 수 있습니다.", excerpt: "\(before) \(after)", replacing: "\(before) \(after)", with: before + after)
                }
            }
            var listedHanja: Set<String> = []
            for removal in pieces.flatMap(\.evidence.removedHanja) where listedHanja.insert("\(removal.preceding)(\(removal.hanja))").inserted {
                let gloss = "(\(removal.hanja))"
                let reason = "한자 괄호를 지웠습니다: \(gloss)"
                if removal.preceding.isEmpty {
                    add(.removedHanja, reason, excerpt: gloss)
                } else {
                    add(.removedHanja, reason, excerpt: removal.preceding, replacing: removal.preceding, with: removal.preceding + gloss)
                }
            }
            let lowPieces = pieces.filter { ($0.evidence.confidence ?? 1) < lowConfidenceThreshold }
            for piece in lowPieces {
                add(.lowConfidence, "인식 신뢰도가 낮습니다(\(Int((piece.evidence.confidence ?? 0) * 100))%).", excerpt: piece.text)
            }
            for word in unstableWords(in: pieces) {
                let fixes = removingWord(word, from: meanings).map { remaining in
                    [OCRReviewFix(label: "\(word) 지우기", replacementLine: line.replacingMeanings(with: remaining))]
                } ?? []
                items.append(item(line, .meaning, .unstableReading, "인식 결과가 엇갈립니다. 괄호 밖 한자나 흐린 글자였을 수 있습니다.", excerpt: word, fixes: fixes))
            }
        } else {
            for (before, after) in suffixSpacePairs(in: meanings) {
                add(.wrapSpace, "어미 앞 공백이 줄바꿈에서 생겼을 수 있습니다.", excerpt: "\(before) \(after)", replacing: "\(before) \(after)", with: before + after)
            }
        }
        if let stray = strayLatinOrDigits(in: meanings) {
            add(.strayLatinOrDigit, "뜻에 영문자나 숫자가 섞여 있습니다.", excerpt: stray)
        }
        if !hasBalancedParentheses(meanings) {
            add(.unbalancedParenthesis, "괄호 짝이 맞지 않습니다.", excerpt: meanings)
        }
        for (new, existing) in nearExistingMeanings(meanings, of: line.term, library: context.library) {
            add(.nearExistingMeaning, "기존 뜻 '\(existing)'과 한 글자 다릅니다.", excerpt: new, replacing: new, with: existing)
        }
        return items
    }

    private static let readingSeparators = CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",，;()（）[]·•."))

    private static func readingTokens(in text: String) -> [String] {
        text.components(separatedBy: readingSeparators).filter { !$0.isEmpty }
    }

    /// Hangul words most of Vision's other readings of the line disagree
    /// with. Hanja outside parentheses come back as plausible Hangul that
    /// changes from reading to reading (`明示` as `배치` / `배지` / `배기`),
    /// while printed Hangul repeats, at most with a character dropped
    /// (`다루다` / `다루`). A clean reference page flags a few genuinely
    /// ambiguous words too, which the reviewer confirms away.
    private static func unstableWords(in pieces: [OCRMeaningPiece]) -> [String] {
        var words: [String] = []
        for piece in pieces where !piece.evidence.alternatives.isEmpty {
            let readings = piece.evidence.alternatives.map { readingTokens(in: $0) }
            for word in readingTokens(in: piece.text) where !words.contains(word) {
                guard word.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) }) else { continue }
                let disagreeing = readings.filter { tokens in
                    !tokens.contains { $0 == word || isOneDeletion($0, of: word) }
                }
                if disagreeing.count * 2 > readings.count {
                    words.append(word)
                }
            }
        }
        return words
    }

    /// Whether `shorter` is `word` with one character dropped.
    private static func isOneDeletion(_ shorter: String, of word: String) -> Bool {
        guard shorter.count + 1 == word.count else { return false }
        var remaining = Substring(shorter)
        var skipped = false
        for character in word {
            if remaining.first == character {
                remaining = remaining.dropFirst()
            } else if skipped {
                return false
            } else {
                skipped = true
            }
        }
        return remaining.isEmpty
    }

    /// The meanings without `word`: a whole comma item goes with its comma,
    /// a whole word inside an item with one space beside it; nil when the
    /// word only occurs inside longer words (`배치하다`, `가배치`).
    static func removingWord(_ word: String, from meanings: String) -> String? {
        var items = meanings.components(separatedBy: ", ")
        if let index = items.firstIndex(of: word) {
            items.remove(at: index)
            return items.joined(separator: ", ")
        }
        func isBoundary(_ index: String.Index) -> Bool {
            meanings[index].unicodeScalars.allSatisfy(readingSeparators.contains)
        }
        var searchStart = meanings.startIndex
        while let range = meanings.range(of: word, range: searchStart..<meanings.endIndex) {
            searchStart = range.upperBound
            let opensWord = range.lowerBound == meanings.startIndex || isBoundary(meanings.index(before: range.lowerBound))
            let closesWord = range.upperBound == meanings.endIndex || isBoundary(range.upperBound)
            guard opensWord, closesWord else { continue }
            var lower = range.lowerBound
            var upper = range.upperBound
            if lower > meanings.startIndex, meanings[meanings.index(before: lower)] == " " {
                lower = meanings.index(before: lower)
            } else if upper < meanings.endIndex, meanings[upper] == " " {
                upper = meanings.index(after: upper)
            }
            return meanings.replacingCharacters(in: lower..<upper, with: "")
        }
        return nil
    }

    /// Without evidence, only suffixes that are never separate words in a
    /// meaning are flagged, so `다시 한 번` stays quiet.
    private static let unambiguousSuffixes: Set<String> = [
        "하다", "되다", "스럽다", "롭다", "시키다", "적인", "적으로", "스러운"
    ]

    private static func suffixSpacePairs(in meanings: String) -> [(String, String)] {
        let words = meanings.split(separator: " ").map(String.init)
        return zip(words, words.dropFirst()).compactMap { before, after in
            let suffix = after.trimmingCharacters(in: CharacterSet(charactersIn: ",，)）"))
            guard endsWithHangulSyllable(before), unambiguousSuffixes.contains(suffix) else { return nil }
            return (before, after)
        }
    }

    private static func strayLatinOrDigits(in meanings: String) -> String? {
        var depth = 0
        var stray = ""
        for character in meanings {
            switch character {
            case "(", "（", "[":
                depth += 1
            case ")", "）", "]":
                depth = max(depth - 1, 0)
            default:
                if depth == 0, character.isASCII, character.isLetter || character.isNumber {
                    stray.append(character)
                }
            }
        }
        return stray.isEmpty ? nil : stray
    }

    private static func hasBalancedParentheses(_ meanings: String) -> Bool {
        var depth = 0
        for character in meanings {
            switch character {
            case "(", "（":
                depth += 1
            case ")", "）":
                depth -= 1
                guard depth >= 0 else { return false }
            default:
                continue
            }
        }
        return depth == 0
    }

    /// A new meaning one syllable away from an existing meaning of the same
    /// headword is more likely a misread than a new sense.
    private static func nearExistingMeanings(
        _ meanings: String,
        of term: String,
        library: OCRLibraryIndex
    ) -> [(new: String, existing: String)] {
        let existing = library.meanings(of: term)
        guard !existing.isEmpty else { return [] }
        let existingSet = Set(existing)
        return MeaningTextSplitter.split(meanings).compactMap { meaning in
            guard !existingSet.contains(meaning),
                  let match = existing.first(where: { isOneSyllableSubstitution(meaning, $0) }) else {
                return nil
            }
            return (meaning, match)
        }
    }

    private static func isOneSyllableSubstitution(_ lhs: String, _ rhs: String) -> Bool {
        let left = Array(lhs)
        let right = Array(rhs)
        guard left.count == right.count, left.count >= 2 else { return false }
        return zip(left, right).filter { $0 != $1 }.count == 1
    }

    // MARK: Helpers

    private static func item(
        _ line: ParsedLine,
        _ field: OCRReviewItem.Field,
        _ kind: OCRReviewItem.Kind,
        _ reason: String,
        excerpt: String,
        fixes: [OCRReviewFix]
    ) -> OCRReviewItem {
        OCRReviewItem(
            lineNumber: line.number,
            term: line.term,
            field: field,
            kind: kind,
            reason: reason,
            excerpt: excerpt,
            fixes: fixes,
            line: line.text
        )
    }

    private static func lastWord(of text: String) -> String {
        String(text.split(separator: " ").last ?? "")
    }

    /// The first word without the item separator after it.
    private static func firstWord(of text: String) -> String {
        String(text.split(separator: " ").first ?? "").trimmingCharacters(in: CharacterSet(charactersIn: ",，;"))
    }

    private static func endsWithHangulSyllable(_ text: String) -> Bool {
        text.unicodeScalars.last.map { (0xAC00...0xD7A3).contains($0.value) } ?? false
    }

    private static func startsWithHangulSyllable(_ text: String) -> Bool {
        text.unicodeScalars.first.map { (0xAC00...0xD7A3).contains($0.value) } ?? false
    }
}
