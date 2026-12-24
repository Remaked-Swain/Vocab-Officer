import Foundation
import SwiftData

/// The unsaved intake text with what a corrector needs to check it against the
/// original page and to write aids. It carries no learning history.
struct IntakeRequestFile: Codable, Equatable, Sendable {
    /// Something OCR review doubts about a line.
    struct Hint: Codable, Equatable, Sendable {
        let line: String
        let reason: String
        let excerpt: String
    }

    static let format = "vocab-intake-request"
    static let currentVersion = 1

    var format = Self.format
    var version = Self.currentVersion
    let lines: [String]
    let suspectedMissingNumbers: [String]
    let hints: [Hint]
    /// Library words the lines would merge with; an aid must cover their
    /// meanings as well.
    let existingWords: [IntakeExistingWord]

    func encoded() throws -> Data { try JSONEncoder.readableFile.encode(self) }
}

struct IntakeExistingWord: Codable, Equatable, Sendable {
    let term: String
    let meanings: [String]
    let hasMemoryAid: Bool
}

/// The corrected intake. Every line of the request appears either as a row's
/// `source` or in `removed`, so nothing disappears unnoticed.
struct IntakeResultFile: Codable, Equatable, Sendable {
    struct Aid: Codable, Equatable, Sendable {
        /// Every meaning the aid was written for: the row's and, for an
        /// existing word, the stored ones.
        let meanings: [String]
        let markdown: String
    }

    struct Row: Codable, Equatable, Sendable {
        /// The request line this row came from; nil for a word OCR missed.
        let source: String?
        let term: String
        let meanings: [String]
        /// What the user should check before saving.
        let note: String?
        let memoryAid: Aid?
    }

    static let format = "vocab-intake-result"
    static let currentVersion = 1
    static let maximumByteCount = 20_000_000

    var format = Self.format
    var version = Self.currentVersion
    /// Stored as the aids' model name, e.g. `claude-opus-5-6`.
    let author: String
    let rows: [Row]
    let removed: [String]

    @concurrent
    static func read(at url: URL) async throws -> IntakeResultFile {
        guard let data = try PickedFile.data(at: url, maximumByteCount: maximumByteCount) else {
            throw IntakeCorrectionError.unreadableFile
        }
        return try decoded(from: data)
    }

    static func decoded(from data: Data) throws(IntakeCorrectionError) -> IntakeResultFile {
        guard let file = try? JSONDecoder().decode(IntakeResultFile.self, from: data),
              file.format == format,
              file.version == currentVersion,
              (1...60).contains(file.author.count),
              !file.rows.isEmpty else { throw .unreadableFile }
        return file
    }
}

enum IntakeCorrectionError: LocalizedError, Equatable {
    case unreadableFile
    case inputChanged
    case invalidRow(String)

    var errorDescription: String? {
        switch self {
        case .unreadableFile:
            "교정 결과 파일이 아니거나 형식이 올바르지 않습니다. 입력 내용은 바뀌지 않았습니다."
        case .inputChanged:
            "내보낸 뒤 입력 내용이 바뀌어 교정 결과를 적용하지 않았습니다. 다시 내보내 주세요."
        case .invalidRow(let term):
            "'\(term)'의 단어나 뜻 형식이 올바르지 않아 교정 결과를 적용하지 않았습니다."
        }
    }
}

/// A result applied to the intake text: the new text, what changed, and the
/// aids that wait for the save.
struct IntakeCorrection: Equatable, Sendable {
    enum Change: Equatable, Sendable {
        case unchanged
        case edited(original: String)
        case added
    }

    struct Row: Equatable, Sendable {
        let line: String
        let term: String
        let normalizedTerm: String
        let change: Change
        let note: String?
    }

    let rows: [Row]
    let removedLines: [String]
    /// Accepted aids by normalized headword.
    let aids: [String: DraftMemoryAid]
    /// Normalized headwords whose aid failed `MemoryAidQualityGate`.
    let rejectedAids: Set<String>

    var text: String { rows.map(\.line).joined(separator: "\n") }

    init(_ file: IntakeResultFile, correcting text: String) throws(IntakeCorrectionError) {
        let currentLines = Self.lines(of: text)
        let sources = Set(file.rows.compactMap(\.source))
        // A line both kept and removed would show as removed yet be saved.
        guard sources.isDisjoint(with: file.removed) else { throw .unreadableFile }
        guard sources.union(file.removed) == Set(currentLines) else { throw .inputChanged }

        var rows: [Row] = []
        var aids: [String: DraftMemoryAid] = [:]
        var rejectedAids: Set<String> = []
        for fileRow in file.rows {
            let row = try Self.row(from: fileRow)
            rows.append(row)
            guard let aid = fileRow.memoryAid else { continue }
            if let markdown = try? MemoryAidQualityGate.accept(aid.markdown, headword: row.term) {
                aids[row.normalizedTerm] = DraftMemoryAid(
                    markdown: markdown, author: file.author, coveredMeanings: aid.meanings
                )
            } else {
                rejectedAids.insert(row.normalizedTerm)
            }
        }
        self.rows = rows
        removedLines = file.removed
        self.aids = aids
        // Rows of one headword share its aid, so an accepted one settles it.
        self.rejectedAids = rejectedAids.subtracting(aids.keys)
    }

    /// The lines the paste parser would read, trimmed as it trims them.
    static func lines(of text: String) -> [String] {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("```") }
    }

    /// Writes the row as `headword<TAB>meanings` and requires that the parser
    /// reads back exactly the row, so the text cannot differ from the file.
    private static func row(from row: IntakeResultFile.Row) throws(IntakeCorrectionError) -> Row {
        let line = "\(row.term)\t\(row.meanings.joined(separator: ", "))"
        guard let draft = singleDraft(in: line),
              draft.term == row.term,
              MeaningTextSplitter.split(draft.meanings) == row.meanings else { throw .invalidRow(row.term) }
        return Row(
            line: line,
            term: row.term,
            normalizedTerm: TextNormalizer.normalizeEnglish(row.term),
            change: change(from: row.source, to: row),
            note: row.note
        )
    }

    private static func change(from source: String?, to row: IntakeResultFile.Row) -> Change {
        guard let source else { return .added }
        guard let original = singleDraft(in: source),
              original.term == row.term,
              MeaningTextSplitter.split(original.meanings) == row.meanings else {
            return .edited(original: source)
        }
        return .unchanged
    }

    private static func singleDraft(in line: String) -> WordDraft? {
        guard let drafts = try? DailyIntakePasteParser.parse(line), drafts.count == 1 else { return nil }
        return drafts[0]
    }
}

/// What saving now would do with a row's aid.
enum IntakeAidState: Equatable, Sendable {
    /// Saved together with the word.
    case ready
    /// Saved together with the word in place of the aid it has now.
    case replacing
    /// The stored aid still covers the word.
    case alreadyStored
    case missing
    case rejected
    /// The headword or meanings no longer match what the aid was written for.
    case outdated
}

/// One line of the correction list, prepared for display.
struct IntakeCorrectionItem: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case unchanged
        case edited(original: String)
        case added
        case removed
    }

    let id: Int
    let term: String
    let text: String
    let kind: Kind
    let note: String?
    /// Nil for a removed line.
    let aidState: IntakeAidState?
    let aidMarkdown: String?

    /// 0 for a question to the user, 1 for a change or a missing aid, 2 for a
    /// row that is as recognized.
    private var attentionRank: Int {
        if note != nil { return 0 }
        return kind == .unchanged && hasAid ? 2 : 1
    }

    /// Whether the word has a current aid once saved.
    var hasAid: Bool {
        switch aidState {
        case .ready, .replacing, .alreadyStored: true
        case .missing, .rejected, .outdated, nil: false
        }
    }

    /// Rows that need a look first, equal ones in intake order.
    static func items(
        of correction: IntakeCorrection,
        drafts: [WordDraft],
        existingWords: [IntakeExistingWord]
    ) -> [IntakeCorrectionItem] {
        var meaningsByTerm = drafts.reduce(into: [String: [String]]()) { result, draft in
            result[TextNormalizer.normalizeEnglish(draft.term), default: []]
                += MeaningTextSplitter.split(draft.meanings)
        }
        var storedByTerm: [String: IntakeExistingWord] = [:]
        for word in existingWords {
            let term = TextNormalizer.normalizeEnglish(word.term)
            storedByTerm[term] = word
            meaningsByTerm[term]? += word.meanings
        }

        func aidState(of term: String) -> IntakeAidState {
            if correction.rejectedAids.contains(term) { return .rejected }
            guard let meanings = meaningsByTerm[term] else { return .outdated }
            let stored = storedByTerm[term].flatMap { $0.hasMemoryAid ? $0 : nil }
            if let aid = correction.aids[term] {
                guard aid.covers(meanings) else { return .outdated }
                return stored == nil ? .ready : .replacing
            }
            guard let stored else { return .missing }
            let merged = Set(meanings.map(TextNormalizer.normalizeKorean))
            return merged == Set(stored.meanings.map(TextNormalizer.normalizeKorean)) ? .alreadyStored : .missing
        }

        let rows = correction.rows.enumerated().map { index, row in
            let kind: Kind = switch row.change {
            case .unchanged: .unchanged
            case .edited(let original): .edited(original: original)
            case .added: .added
            }
            return IntakeCorrectionItem(
                id: index,
                term: row.term,
                text: row.line,
                kind: kind,
                note: row.note,
                aidState: aidState(of: row.normalizedTerm),
                aidMarkdown: correction.aids[row.normalizedTerm]?.markdown
            )
        }
        let removed = correction.removedLines.enumerated().map { index, line in
            IntakeCorrectionItem(
                id: rows.count + index, term: line, text: line, kind: .removed,
                note: nil, aidState: nil, aidMarkdown: nil
            )
        }
        return (rows + removed).sorted { ($0.attentionRank, $0.id) < ($1.attentionRank, $1.id) }
    }
}

extension VocabLibraryReadModel {
    /// The library words these headwords would merge with.
    @concurrent
    static func intakeExistingWords(
        for terms: [String],
        in container: ModelContainer
    ) async throws -> [IntakeExistingWord] {
        let normalizedTerms = Array(Set(terms.map(TextNormalizer.normalizeEnglish)))
        guard !normalizedTerms.isEmpty else { return [] }
        let context = ModelContext(container)
        var descriptor = FetchDescriptor<WordRecord>(predicate: #Predicate {
            $0.deletedAt == nil && normalizedTerms.contains($0.normalizedTerm)
        })
        descriptor.relationshipKeyPathsForPrefetching = [\.meanings]
        let words = try context.fetch(descriptor).map(WordSummary.init)
        return try MemoryAidIndex(context: context).marking(words)
            .sorted { $0.normalizedTerm < $1.normalizedTerm }
            .map { IntakeExistingWord(term: $0.term, meanings: $0.meanings, hasMemoryAid: $0.hasMemoryAid) }
    }
}
