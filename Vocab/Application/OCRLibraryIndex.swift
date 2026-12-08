import Foundation
import SwiftData

extension VocabLibraryReadModel {
    /// Headwords and meanings of every nondeleted word for OCR review,
    /// indexed off the main actor once per store revision. OCR intake is
    /// macOS-only, so this lives beside the index rather than in the shared
    /// read model.
    @concurrent
    static func ocrReviewLibrary(in container: ModelContainer) async throws -> OCRLibraryIndex {
        let context = ModelContext(container)
        var descriptor = FetchDescriptor<WordRecord>(predicate: #Predicate { $0.deletedAt == nil })
        descriptor.relationshipKeyPathsForPrefetching = [\.meanings]
        let entries = try context.fetch(descriptor).map { word in
            OCRLibraryIndex.Entry(term: word.normalizedTerm, meanings: word.activeMeanings.map(\.text))
        }
        return OCRLibraryIndex(entries: entries)
    }
}

/// Headwords and meanings of the existing library, indexed once per library
/// change so OCR review finds exact and near headwords without scanning the
/// library per row.
struct OCRLibraryIndex: Sendable {
    struct Entry: Sendable {
        let term: String
        let meanings: [String]
    }

    static let empty = OCRLibraryIndex(entries: [])

    /// Normalized headword → its active meanings.
    private let meaningsByTerm: [String: [String]]
    /// Each headword and every one-deletion variant → headwords. Two words
    /// within one edit (insert, delete, replace) share a key.
    private let termsByDeletionKey: [String: [String]]
    /// Confusable-glyph skeleton (`rn`→`m`, `1`/`i`→`l`, `0`→`o`) → headwords.
    private let termsBySkeleton: [String: [String]]

    init(entries: [Entry]) {
        var meaningsByTerm: [String: [String]] = [:]
        var termsByDeletionKey: [String: [String]] = [:]
        var termsBySkeleton: [String: [String]] = [:]
        meaningsByTerm.reserveCapacity(entries.count)
        for entry in entries {
            let term = TextNormalizer.normalizeEnglish(entry.term)
            guard !term.isEmpty else { continue }
            guard meaningsByTerm[term] == nil else {
                meaningsByTerm[term, default: []] += entry.meanings
                continue
            }
            meaningsByTerm[term] = entry.meanings
            for key in Self.deletionKeys(of: term) {
                termsByDeletionKey[key, default: []].append(term)
            }
            termsBySkeleton[Self.confusableSkeleton(of: term), default: []].append(term)
        }
        self.meaningsByTerm = meaningsByTerm
        self.termsByDeletionKey = termsByDeletionKey
        self.termsBySkeleton = termsBySkeleton
    }

    var isEmpty: Bool { meaningsByTerm.isEmpty }

    func contains(_ term: String) -> Bool {
        meaningsByTerm[TextNormalizer.normalizeEnglish(term)] != nil
    }

    func meanings(of term: String) -> [String] {
        meaningsByTerm[TextNormalizer.normalizeEnglish(term)] ?? []
    }

    /// Other headwords one edit away or differing only by confusable glyphs,
    /// confusable matches first, in a stable order. Cost is
    /// O(length² + matches), independent of the library size.
    func nearHeadwords(of term: String, limit: Int = 3) -> [String] {
        let term = TextNormalizer.normalizeEnglish(term)
        guard !term.isEmpty else { return [] }
        var candidates = (termsBySkeleton[Self.confusableSkeleton(of: term)] ?? []).sorted()
        var oneEdit: Set<String> = []
        for key in Self.deletionKeys(of: term) {
            for candidate in termsByDeletionKey[key] ?? [] where Self.isOneEditApart(term, candidate) {
                oneEdit.insert(candidate)
            }
        }
        candidates += oneEdit.sorted()
        var result: [String] = []
        for candidate in candidates where candidate != term && !result.contains(candidate) {
            result.append(candidate)
            if result.count == limit {
                break
            }
        }
        return result
    }

    static func deletionKeys(of term: String) -> [String] {
        let characters = Array(term)
        var keys = [term]
        keys.reserveCapacity(characters.count + 1)
        for index in characters.indices {
            var deleted = characters
            deleted.remove(at: index)
            keys.append(String(deleted))
        }
        return keys
    }

    /// The glyph shape Vision confuses, so `rnodel` and `model` match.
    static func confusableSkeleton(of term: String) -> String {
        let merged = term
            .replacingOccurrences(of: "rn", with: "m")
            .replacingOccurrences(of: "cl", with: "d")
            .replacingOccurrences(of: "vv", with: "w")
        return String(merged.map { character -> Character in
            switch character {
            case "1", "i", "I", "|", "!": "l"
            case "0", "O": "o"
            case "5": "s"
            default: character
            }
        })
    }

    static func isOneEditApart(_ lhs: String, _ rhs: String) -> Bool {
        let left = Array(lhs)
        let right = Array(rhs)
        guard abs(left.count - right.count) <= 1, lhs != rhs else { return false }
        let (shorter, longer) = left.count <= right.count ? (left, right) : (right, left)
        var shorterIndex = 0
        var longerIndex = 0
        var edits = 0
        while shorterIndex < shorter.count, longerIndex < longer.count {
            if shorter[shorterIndex] == longer[longerIndex] {
                shorterIndex += 1
                longerIndex += 1
                continue
            }
            edits += 1
            guard edits <= 1 else { return false }
            if shorter.count == longer.count {
                shorterIndex += 1
            }
            longerIndex += 1
        }
        return edits + (longer.count - longerIndex) <= 1
    }
}
