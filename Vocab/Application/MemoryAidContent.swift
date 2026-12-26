import Foundation
import SwiftData

/// Why a new aid was not accepted, phrased as an instruction to its writer.
enum MemoryAidRejection: Error, Equatable {
    case malformed
    case strategyCount
    case associationMissesCue
    case exampleMissesHeadword

    var instruction: String {
        switch self {
        case .malformed:
            "it did not follow the output format, or a line was a placeholder, too short, or too long."
        case .strategyCount:
            "it must not contain both of the sections 형태/어원 and 연상 포인트."
        case .associationMissesCue:
            "연상 포인트 must be written as \"cue → meaning\", starting from a cue in the word itself. Leave the section out when there is none."
        case .exampleMissesHeadword:
            "every English example must contain the word itself."
        }
    }
}

enum MemoryAidQualityGate {
    private enum Section: String, CaseIterable {
        case hook = "## 한줄 기억"
        case etymology = "## 형태/어원"
        case association = "## 연상 포인트"
        case examples = "## 예문"
        case comparison = "## 비교"
    }

    struct Example: Equatable, Sendable {
        let english: String
        let korean: String
    }

    struct ParsedMemoryAid: Equatable, Sendable {
        let hook: String
        let etymology: String?
        let association: String?
        let examples: [Example]
        let comparison: String?

        var normalizedMarkdown: String {
            let exampleLines = examples.flatMap { ["- EN: \($0.english)", "- KO: \($0.korean)"] }
            let sections: [(Section, [String])] = [
                (.hook, ["- \(hook)"]),
                (.etymology, etymology.map { ["- \($0)"] } ?? []),
                (.association, association.map { ["- \($0)"] } ?? []),
                (.examples, exampleLines),
                (.comparison, comparison.map { ["- \($0)"] } ?? [])
            ]
            return sections
                .filter { !$0.1.isEmpty }
                .map { ([$0.0.rawValue] + $0.1).joined(separator: "\n") }
                .joined(separator: "\n\n")
        }
    }

    /// Version of the content rules, stored with every aid; an aid of an older
    /// version counts as outdated.
    static let rulesVersion = 5

    private static let maximumExampleCount = 3

    static func accept(_ markdown: String, for word: WordRecord) throws(MemoryAidRejection) -> String {
        try accept(markdown, headword: word.term)
    }

    /// Accepts a newly written aid for `headword` as normalized Markdown.
    /// Stricter than `parsed`, which must keep reading aids stored under older
    /// rules.
    static func accept(_ markdown: String, headword: String) throws(MemoryAidRejection) -> String {
        guard let aid = parsed(markdown) else { throw .malformed }
        guard aid.etymology == nil || aid.association == nil else { throw .strategyCount }
        guard aid.association.map(leadsFromCue) ?? true else { throw .associationMissesCue }
        guard aid.examples.allSatisfy({ MemoryAidHeadwordMatcher.contains(headword, in: $0.english) }) else {
            throw .exampleMissesHeadword
        }
        return aid.normalizedMarkdown
    }

    /// Whether an association reads "cue → meaning". This keeps out a scene
    /// that only pictures the meaning; whether the cue is good is for review.
    private static func leadsFromCue(_ association: String) -> Bool {
        let steps = association.components(separatedBy: "→")
        return steps.count > 1 && steps.allSatisfy { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// Reads any stored aid. Every section except 한줄 기억 and 예문 is optional,
    /// so aids written with the former five fixed sections stay readable.
    static func parsed(_ markdown: String) -> ParsedMemoryAid? {
        guard markdown.count <= 1_600, let sections = sectionLines(of: markdown) else { return nil }
        guard let hook = parseSingleBullet(sections[.hook], minimumLength: 8),
              let examples = parseExamples(sections[.examples]) else { return nil }

        var optionalValues: [Section: String] = [:]
        for section in [Section.etymology, .association, .comparison] {
            guard let lines = sections[section], lines != ["- 없음"] else { continue }
            guard let value = parseSingleBullet(lines, minimumLength: section == .comparison ? 6 : 8) else { return nil }
            optionalValues[section] = value
        }

        return ParsedMemoryAid(
            hook: hook,
            etymology: optionalValues[.etymology],
            association: optionalValues[.association],
            examples: examples,
            comparison: optionalValues[.comparison]
        )
    }

    /// Splits into known sections; nil for text outside them, an unknown or
    /// repeated heading, or headings out of order.
    private static func sectionLines(of markdown: String) -> [Section: [String]]? {
        var result: [Section: [String]] = [:]
        var remainingSections = Section.allCases[...]
        var current: Section?
        for rawLine in markdown.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("#") {
                guard let index = remainingSections.firstIndex(where: { $0.rawValue == line }) else { return nil }
                current = remainingSections[index]
                result[remainingSections[index]] = []
                remainingSections = remainingSections[(index + 1)...]
            } else {
                guard let current else { return nil }
                result[current, default: []].append(line)
            }
        }
        return result
    }

    private static func parseSingleBullet(_ lines: [String]?, minimumLength: Int) -> String? {
        guard let lines, lines.count == 1 else { return nil }
        guard lines[0].hasPrefix("- ") else { return nil }
        let value = String(lines[0].dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard isReadable(value, minimumLength: minimumLength, maxLength: 90) else { return nil }
        return value
    }

    private static func parseExamples(_ lines: [String]?) -> [Example]? {
        guard let lines, !lines.isEmpty, lines.count.isMultiple(of: 2),
              lines.count / 2 <= maximumExampleCount else { return nil }
        var examples: [Example] = []
        for index in stride(from: 0, to: lines.count, by: 2) {
            guard lines[index].hasPrefix("- EN: "), lines[index + 1].hasPrefix("- KO: ") else { return nil }
            let english = String(lines[index].dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
            let korean = String(lines[index + 1].dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard isReadable(english, minimumLength: 12, maxLength: 120),
                  isReadable(korean, minimumLength: 8, maxLength: 120) else { return nil }
            examples.append(Example(english: english, korean: korean))
        }
        return examples
    }

    private static func isReadable(_ value: String, minimumLength: Int, maxLength: Int) -> Bool {
        guard value.count >= minimumLength, value.count <= maxLength else { return false }
        guard !value.contains("\n"), !value.contains("```"), !value.contains("##") else { return false }
        let lowercased = value.lowercased()
        let placeholderPatterns = [
            "...",
            "todo",
            "placeholder",
            "핵심 기억",
            "소리 연상",
            "예문 작성",
            "설명 필요"
        ]
        guard !placeholderPatterns.contains(where: lowercased.contains) else { return false }
        return true
    }

    static func contentSignature(for word: WordRecord) -> String {
        contentSignature(normalizedTerm: word.normalizedTerm, meanings: word.activeMeanings.map(\.text))
    }

    /// Ties an aid to the headword and meanings it was written for.
    static func contentSignature(normalizedTerm: String, meanings: [String]) -> String {
        "\(normalizedTerm)|\(meanings.sorted().joined(separator: "|"))"
    }
}

/// Finds a headword or phrase in an example sentence, allowing regular
/// inflection. It catches examples written for another word; it is not a
/// morphological analyzer, so an irregular form (went) is asked for again.
enum MemoryAidHeadwordMatcher {
    /// Slots in phrase headwords such as "provide A with B" and "instead of O",
    /// and the "be" of "be accustomed to", which a sentence writes as is, was
    /// or been.
    private static let placeholders: Set<String> = [
        "a", "b", "o", "be", "sb", "sth", "one", "s", "oneself", "someone", "something", "somebody"
    ]

    static func contains(_ headword: String, in sentence: String) -> Bool {
        let sentenceWords = Set(words(in: sentence))
        let alternatives = headword
            .replacingOccurrences(of: #"\([^)]*\)"#, with: " ", options: .regularExpression)
            .split(whereSeparator: { "/,;".contains($0) })
            .map { words(in: String($0)).filter { !placeholders.contains($0) } }
            .filter { !$0.isEmpty }
        guard !alternatives.isEmpty else { return true }
        return alternatives.contains { required in
            required.allSatisfy { !regularForms(of: $0).isDisjoint(with: sentenceWords) }
        }
    }

    private static func words(in text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: { !$0.isLetter })
            .map(String.init)
    }

    /// The base itself and every regular spelling of its inflections. A
    /// spelling that is another word (cat, cater) is a tolerated false match.
    private static func regularForms(of base: String) -> Set<String> {
        var forms: Set<String> = [base]
        func add(_ stem: some StringProtocol, _ endings: [String]) {
            forms.formUnion(endings.map { stem + $0 })
        }
        add(base, ["s", "es", "ed", "ing", "er", "est"])
        if base.hasSuffix("e") {
            add(base, ["d", "r", "st"])
            add(base.dropLast(), ["ing"])
        }
        if base.hasSuffix("ie") { add(base.dropLast(2), ["ying"]) }
        if base.hasSuffix("y") { add(base.dropLast(), ["ies", "ied", "ier", "iest"]) }
        if base.hasSuffix("is") { add(base.dropLast(2), ["es"]) }
        if base.hasSuffix("c") { add(base, ["ked", "king"]) }
        if let last = base.last, !"aeiouwxy".contains(last) {
            add(base + String(last), ["es", "ed", "ing", "er", "est"])
        }
        return forms
    }
}

/// Stores aids written outside the app next to their words. The caller saves,
/// so an aid can share the save that registers its word.
struct MemoryAidWriter {
    private let context: ModelContext
    private var newestByWord: [UUID: MemoryAidCacheRecord]

    /// `wordIDs` limits the lookup of existing aids; nil reads all of them.
    init(context: ModelContext, wordIDs: [UUID]? = nil) throws {
        self.context = context
        var descriptor = FetchDescriptor<MemoryAidCacheRecord>(predicate: #Predicate { $0.deletedAt == nil })
        if let wordIDs {
            descriptor.predicate = #Predicate { $0.deletedAt == nil && wordIDs.contains($0.wordID) }
        }
        newestByWord = Dictionary(
            try context.fetch(descriptor).map { ($0.wordID, $0) },
            uniquingKeysWith: { $0.generatedAt >= $1.generatedAt ? $0 : $1 }
        )
    }

    /// Stores accepted Markdown for the word's current meanings. An existing
    /// aid is rewritten in place: deleting it would request a full sync audit.
    mutating func store(_ markdown: String, by author: String, for word: WordRecord, at date: Date) {
        let signature = MemoryAidQualityGate.contentSignature(for: word)
        guard let existing = newestByWord[word.id] else {
            let record = MemoryAidCacheRecord(
                wordID: word.id,
                modelRaw: author,
                promptVersion: MemoryAidQualityGate.rulesVersion,
                contentSignature: signature,
                markdown: markdown,
                generatedAt: date
            )
            context.insert(record)
            newestByWord[word.id] = record
            return
        }
        existing.modelRaw = author
        existing.promptVersion = MemoryAidQualityGate.rulesVersion
        existing.contentSignature = signature
        existing.markdown = markdown
        existing.generatedAt = date
        existing.updatedAt = date
    }
}

/// A stored aid prepared for display.
struct StoredMemoryAid: Equatable, Sendable {
    let content: MemoryAidQualityGate.ParsedMemoryAid
    /// The model identifier the aid was stored with.
    let author: String
    let writtenAt: Date
}

/// Reads stored aids on both platforms, without any request: the Mac stores
/// aids and the private CloudKit store carries them to the iPhone.
enum MemoryAidReader {
    /// The newest readable aid for exactly these meanings, whatever author or
    /// rules version it has, so an older one shows until it is replaced (#72).
    private static func newestRecord(
        wordID: UUID,
        signature: String,
        in context: ModelContext
    ) throws -> MemoryAidCacheRecord? {
        let descriptor = FetchDescriptor<MemoryAidCacheRecord>(
            predicate: #Predicate {
                $0.wordID == wordID && $0.contentSignature == signature && $0.deletedAt == nil
            },
            sortBy: [SortDescriptor(\.generatedAt, order: .reverse)]
        )
        return try context.fetch(descriptor).first { MemoryAidQualityGate.parsed($0.markdown) != nil }
    }

    @concurrent
    static func aid(for word: WordSummary, in container: ModelContainer) async throws -> StoredMemoryAid? {
        let record = try newestRecord(
            wordID: word.id,
            signature: word.memoryAidSignature,
            in: ModelContext(container)
        )
        guard let record, let content = MemoryAidQualityGate.parsed(record.markdown) else { return nil }
        return StoredMemoryAid(content: content, author: record.modelRaw, writtenAt: record.generatedAt)
    }
}

/// Which words have an aid for their current meanings, read once per page
/// load instead of once per card.
struct MemoryAidIndex {
    private let signaturesByWord: [UUID: Set<String>]

    init(context: ModelContext) throws {
        var descriptor = FetchDescriptor<MemoryAidCacheRecord>(predicate: #Predicate { $0.deletedAt == nil })
        descriptor.propertiesToFetch = [\.wordID, \.contentSignature]
        signaturesByWord = try context.fetch(descriptor).reduce(into: [:]) { result, record in
            result[record.wordID, default: []].insert(record.contentSignature)
        }
    }

    func marking(_ words: [WordSummary]) -> [WordSummary] {
        words.map { word in
            var marked = word
            marked.hasMemoryAid = signaturesByWord[word.id]?.contains(word.memoryAidSignature) ?? false
            return marked
        }
    }
}

extension WordSummary {
    var memoryAidSignature: String {
        MemoryAidQualityGate.contentSignature(normalizedTerm: normalizedTerm, meanings: meanings)
    }
}
