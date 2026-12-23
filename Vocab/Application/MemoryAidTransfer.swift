import Foundation
import SwiftData

/// Words that still need an aid, most urgent first, written to a file the user
/// chooses. It carries nothing beyond what writing the aids needs.
struct MemoryAidRequestFile: Codable, Equatable, Sendable {
    struct Word: Codable, Equatable, Sendable {
        let id: UUID
        let term: String
        let meanings: [String]
        /// 0 for a word that is not waiting for review.
        let reviewPriority: Int
    }

    static let format = "vocab-memory-aid-request"
    static let currentVersion = 1

    var format = Self.format
    var version = Self.currentVersion
    let words: [Word]

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

/// Aids written outside the app. `term` and `meanings` repeat the request, so
/// an aid for a word edited in the meantime is recognized as outdated.
struct MemoryAidResultFile: Codable, Equatable, Sendable {
    struct Aid: Codable, Equatable, Sendable {
        let id: UUID
        let term: String
        let meanings: [String]
        let markdown: String
    }

    static let format = "vocab-memory-aid-result"
    static let currentVersion = 1
    static let maximumByteCount = 20_000_000

    var format = Self.format
    var version = Self.currentVersion
    /// Stored as the aid's model name, e.g. `claude-opus-5-6`.
    let author: String
    let aids: [Aid]

    /// Reads a file the user picked, refusing an oversized one before loading it.
    @concurrent
    static func data(at url: URL) async throws -> Data {
        let hasScope = url.startAccessingSecurityScopedResource()
        defer { if hasScope { url.stopAccessingSecurityScopedResource() } }
        guard let byteCount = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              byteCount <= maximumByteCount else { throw MemoryAidTransferError.unreadableFile }
        return try Data(contentsOf: url)
    }

    static func decoded(from data: Data) throws -> MemoryAidResultFile {
        guard data.count <= maximumByteCount,
              let file = try? JSONDecoder().decode(MemoryAidResultFile.self, from: data),
              file.format == format,
              file.version == currentVersion,
              (1...60).contains(file.author.count) else {
            throw MemoryAidTransferError.unreadableFile
        }
        return file
    }
}

struct MemoryAidImportSummary: Equatable, Sendable {
    var importedCount = 0
    /// Deleted, retired or unknown words.
    var missingWordCount = 0
    /// Words whose headword or meanings changed after the export.
    var changedWordCount = 0
    /// Headwords whose aid failed `MemoryAidQualityGate`.
    var rejectedTerms: [String] = []
}

enum MemoryAidTransferError: LocalizedError, Equatable {
    case unreadableFile
    case nothingToExport

    var errorDescription: String? {
        switch self {
        case .unreadableFile: "암기 도움 파일이 아니거나 형식이 올바르지 않습니다. 단어장은 바뀌지 않았습니다."
        case .nothingToExport: "암기 도움을 기다리는 단어가 없습니다."
        }
    }
}

/// Mac-only bulk path for memory aids: export the words that need one, import
/// the finished aids. Both run on a fresh background context.
enum MemoryAidTransfer {
    @concurrent
    static func request(in container: ModelContainer) async throws -> MemoryAidRequestFile {
        let context = ModelContext(container)
        var wordDescriptor = FetchDescriptor<WordRecord>(predicate: #Predicate { $0.deletedAt == nil })
        wordDescriptor.relationshipKeyPathsForPrefetching = [\.meanings, \.reviewState]
        let currentVersion = MemoryAidPromptBuilder.version
        let currentAids = try context.fetch(FetchDescriptor<MemoryAidCacheRecord>(
            predicate: #Predicate { $0.deletedAt == nil && $0.promptVersion >= currentVersion }
        ))
        let coveredSignatures = currentAids.reduce(into: [UUID: Set<String>]()) { result, aid in
            result[aid.wordID, default: []].insert(aid.contentSignature)
        }

        let waiting = try context.fetch(wordDescriptor)
            .map(WordSummary.init)
            .filter { !$0.meanings.isEmpty && coveredSignatures[$0.id]?.contains($0.memoryAidSignature) != true }
        guard !waiting.isEmpty else { throw MemoryAidTransferError.nothingToExport }

        let review = waiting.filter(\.needsReview).sorted(by: ReviewCandidateList.isOrderedBefore)
        let rest = waiting.filter { !$0.needsReview }.sorted { $0.createdAt > $1.createdAt }
        return MemoryAidRequestFile(words: (review + rest).map { word in
            MemoryAidRequestFile.Word(
                id: word.id,
                term: word.term,
                meanings: word.meanings,
                reviewPriority: word.needsReview ? word.activePriority : 0
            )
        })
    }

    /// Checks every aid like a generated one and saves the accepted ones at
    /// once. An existing aid is rewritten in place: deleting it would request a
    /// full sync audit.
    @concurrent
    static func importResults(
        from data: Data,
        into container: ModelContainer,
        syncMode: VocabSyncMode = .current(allowsCloudKit: true)
    ) async throws -> MemoryAidImportSummary {
        let file = try MemoryAidResultFile.decoded(from: data)
        let context = ModelContext(container)
        guard syncMode == .localOnly || VocabMutationAuthorityRuntime.permitsMutation(
            container: container,
            context: context
        ) else { throw LearningError.mutationsBlockedForIntegrity }

        var wordDescriptor = FetchDescriptor<WordRecord>(predicate: #Predicate { $0.deletedAt == nil })
        wordDescriptor.relationshipKeyPathsForPrefetching = [\.meanings]
        let words = Dictionary(
            try context.fetch(wordDescriptor).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var newestAids = Dictionary(
            try context.fetch(FetchDescriptor<MemoryAidCacheRecord>(predicate: #Predicate { $0.deletedAt == nil }))
                .map { ($0.wordID, $0) },
            uniquingKeysWith: { $0.generatedAt >= $1.generatedAt ? $0 : $1 }
        )

        var summary = MemoryAidImportSummary()
        let importedAt = Date.now
        for aid in file.aids {
            guard let word = words[aid.id] else {
                summary.missingWordCount += 1
                continue
            }
            let signature = MemoryAidQualityGate.contentSignature(for: word)
            guard signature == MemoryAidQualityGate.contentSignature(
                normalizedTerm: TextNormalizer.normalizeEnglish(aid.term),
                meanings: aid.meanings
            ) else {
                summary.changedWordCount += 1
                continue
            }
            guard let markdown = try? MemoryAidQualityGate.accept(aid.markdown, for: word) else {
                summary.rejectedTerms.append(word.term)
                continue
            }
            if let existing = newestAids[word.id] {
                existing.modelRaw = file.author
                existing.promptVersion = MemoryAidPromptBuilder.version
                existing.contentSignature = signature
                existing.markdown = markdown
                existing.generatedAt = importedAt
                existing.updatedAt = importedAt
            } else {
                let record = MemoryAidCacheRecord(
                    wordID: word.id,
                    modelRaw: file.author,
                    promptVersion: MemoryAidPromptBuilder.version,
                    contentSignature: signature,
                    markdown: markdown,
                    generatedAt: importedAt
                )
                context.insert(record)
                newestAids[word.id] = record
            }
            summary.importedCount += 1
        }
        if context.hasChanges { try context.save() }
        return summary
    }
}

private extension WordSummary {
    var needsReview: Bool { status == .active && activePriority > 0 }
}
